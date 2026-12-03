//
//  IZPackageDownloader.swift
//  IyanZign
//
//  Package transport that reports byte progress, keeps partial transfers in a
//  background URLSession, stores resume data when a connection fails, verifies
//  the destination, and never leaves a half-written package in Downloads.
//

import Foundation
import IyanZignCore

/// Byte-level progress for one transfer.
struct IZDownloadProgress: Sendable, Equatable {
    let bytesWritten: Int64
    let totalBytes: Int64

    var fraction: Double {
        guard totalBytes > 0 else {
            return 0
        }
        return min(1, max(0, Double(bytesWritten) / Double(totalBytes)))
    }
}

/// Downloads packages from a catalog source.
actor IZPackageDownloader {
    /// Smallest payload accepted as a package.
    static let minimumPayloadSize = 4 * 1024
    /// Largest payload accepted as a package.
    static let maximumPayloadSize = 2 * 1024 * 1024 * 1024

    private struct Active: @unchecked Sendable {
        let session: URLSession
        let task: URLSessionDownloadTask
    }

    private let session: URLSession
    private let resumeDirectory: URL
    private var active: [UUID: Active] = [:]

    init(session: URLSession? = nil, resumeDirectory: URL? = nil) {
        self.resumeDirectory = resumeDirectory
            ?? IZAppPaths.containerRoot.appendingPathComponent("ResumeData", isDirectory: true)
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.background(
                withIdentifier: "com.iyanzign.app.downloads"
            )
            configuration.sessionSendsLaunchEvents = true
            configuration.isDiscretionary = false
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Download `url` into the downloads directory as `fileName`.
    func download(_ url: URL, named fileName: String) async throws -> URL {
        try await download(url, named: fileName) { _ in }
    }

    /// Download with byte progress and automatic resume after a failed attempt.
    func download(
        _ url: URL,
        named fileName: String,
        onProgress: @escaping @Sendable (IZDownloadProgress) -> Void
    ) async throws -> URL {
        let identifier = UUID()
        let destination = try prepareDestination(named: fileName)
        let resumeKey = Self.resumeKey(for: url)
        let resumeURL = resumeDirectory.appendingPathComponent(resumeKey)
        var request = URLRequest(url: url)
        request.timeoutInterval = 300
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let resumeData = try? Data(contentsOf: resumeURL)
        let result = try await withTaskCancellationHandler {
            typealias DownloadContinuation = CheckedContinuation<Result<URL, Error>, Error>
            return try await withCheckedThrowingContinuation { (continuation: DownloadContinuation) in
                let delegate = IZDownloadSessionDelegate(
                    onProgress: onProgress
                ) { outcome in
                    Task {
                        await self.finish(identifier)
                    }
                    continuation.resume(returning: outcome)
                }
                let baseConfiguration = session.configuration
                let configuration: URLSessionConfiguration
                if let backgroundIdentifier = baseConfiguration.identifier {
                    let transfer = URLSessionConfiguration.background(
                        withIdentifier: "\(backgroundIdentifier).\(identifier.uuidString)"
                    )
                    transfer.sessionSendsLaunchEvents = true
                    transfer.isDiscretionary = false
                    configuration = transfer
                } else {
                    configuration = baseConfiguration
                }
                let downloadSession = URLSession(
                    configuration: configuration,
                    delegate: delegate,
                    delegateQueue: nil
                )
                let task = resumeData.map { downloadSession.downloadTask(withResumeData: $0) }
                    ?? downloadSession.downloadTask(with: request)
                active[identifier] = Active(session: downloadSession, task: task)
                task.resume()
            }
        } onCancel: {
            Task {
                await self.cancel(identifier)
            }
        }
        switch result {
        case let .success(temporary):
            return try adopt(temporary, into: destination, resumeURL: resumeURL)
        case let .failure(error):
            throw Self.stashResumeData(error, resumeURL: resumeURL, directory: resumeDirectory)
        }
    }

    /// Validate a downloaded payload and move it into its final location.
    ///
    /// The temporary copy is removed on every path, so a rejected package never
    /// leaves an orphan behind, and a resumed download never keeps stale bytes.
    private func adopt(_ temporary: URL, into destination: URL, resumeURL: URL) throws -> URL {
        defer {
            try? FileManager.default.removeItem(at: temporary)
            try? FileManager.default.removeItem(at: resumeURL)
        }
        let size = try Self.size(of: temporary)
        guard size >= Self.minimumPayloadSize else {
            throw IZError.signing("the download is too small to be a package")
        }
        guard size <= Self.maximumPayloadSize else {
            throw IZError.signing("the download is larger than the engine accepts")
        }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    /// Persist resume data when the transfer failed, then build the error to throw.
    ///
    /// Keeping the resume data is what lets the next attempt continue instead of
    /// starting over, so a failed transfer is not simply discarded.
    private static func stashResumeData(
        _ error: Error,
        resumeURL: URL,
        directory: URL
    ) -> IZError {
        if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try? data.write(to: resumeURL, options: .atomic)
        }
        return IZError.transport(message(for: error))
    }

    /// Cancel every transfer started by this actor.
    func cancelAll() {
        let current = Array(active.values)
        active.removeAll()
        for item in current {
            item.task.cancel()
            item.session.finishTasksAndInvalidate()
        }
    }

    // MARK: - Private

    private func finish(_ identifier: UUID) {
        if let item = active.removeValue(forKey: identifier) {
            item.session.finishTasksAndInvalidate()
        }
    }

    private func cancel(_ identifier: UUID) {
        guard let item = active[identifier] else {
            return
        }
        item.task.cancel(byProducingResumeData: { [resumeDirectory] data in
            guard let data else {
                return
            }
            let url = resumeDirectory.appendingPathComponent(Self.resumeKey(for: item.task.originalRequest?.url))
            try? FileManager.default.createDirectory(
                at: resumeDirectory,
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        })
    }

    private func prepareDestination(named fileName: String) throws -> URL {
        let directory = IZAppPaths.downloadsDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(Self.safeName(fileName))
    }

    private static func message(for error: Error) -> String {
        if (error as NSError).code == NSURLErrorCancelled {
            return "the download was cancelled"
        }
        return error.localizedDescription
    }

    private static func size(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    nonisolated private static func resumeKey(for url: URL?) -> String {
        guard let url else {
            return UUID().uuidString
        }
        return IZDigest.hexadecimal(IZDigest.hash(Data(url.absoluteString.utf8), algorithm: .sha256))
    }

    /// Keep the name a package can safely carry on disk.
    private static func safeName(_ fileName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = String(fileName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        let base = trimmed.isEmpty ? "package.ipa" : trimmed
        return base.hasSuffix(".ipa") ? base : "\(base).ipa"
    }
}

/// Bridges URLSession's delegate callbacks into one checked continuation.
private final class IZDownloadSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (IZDownloadProgress) -> Void
    private let onComplete: @Sendable (Result<URL, Error>) -> Void
    private var didResume = false

    init(
        onProgress: @escaping @Sendable (IZDownloadProgress) -> Void,
        onComplete: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.onProgress = onProgress
        self.onComplete = onComplete
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("iyanzign-download-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: location, to: copy)
            resume(with: .success(copy))
        } catch {
            resume(with: .failure(error))
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(
            IZDownloadProgress(
                bytesWritten: totalBytesWritten,
                totalBytes: totalBytesExpectedToWrite
            )
        )
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else {
            return
        }
        resume(with: .failure(error))
    }

    private func resume(with result: Result<URL, Error>) {
        guard !didResume else {
            return
        }
        didResume = true
        onComplete(result)
    }
}

/// Named service surface for the resumable package downloader.
typealias ResumableDownloadManager = IZPackageDownloader
