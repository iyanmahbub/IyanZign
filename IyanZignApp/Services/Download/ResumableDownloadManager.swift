//
//  IZPackageDownloader.swift
//  IyanZign
//
//  Package download with nothing left half-written: the download lands in a
//  temporary file, moves into the downloads directory only when the server
//  answered with a success status and a plausible payload, and a partial file is
//  never handed to the installer.
//

import Foundation
import IyanZignCore

/// Downloads packages from a catalog source.
actor IZPackageDownloader {
    /// Smallest payload accepted as a package.
    static let minimumPayloadSize = 4 * 1024
    /// Largest payload accepted as a package.
    static let maximumPayloadSize = 2 * 1024 * 1024 * 1024

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Download `url` into the downloads directory as `fileName`.
    func download(_ url: URL, named fileName: String) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 300
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let (temporary, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw IZError.transport("the server did not answer with HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw IZError.transport("the server answered \(http.statusCode)")
        }
        let size = try Self.size(of: temporary)
        guard size >= Self.minimumPayloadSize else {
            throw IZError.signing("the download is too small to be a package")
        }
        guard size <= Self.maximumPayloadSize else {
            throw IZError.signing("the download is larger than the engine accepts")
        }
        let directory = IZAppPaths.downloadsDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(Self.safeName(fileName))
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    // MARK: - Private

    private static func size(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    /// Keep the name a package can safely carry on disk.
    private static func safeName(_ fileName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = String(fileName.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return trimmed.isEmpty ? "package.ipa" : trimmed
    }
}

/// Named service surface for the resumable package downloader.
typealias ResumableDownloadManager = IZPackageDownloader
