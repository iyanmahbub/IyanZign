//
//  IZAppModel+Library.swift
//  IyanZign
//
//  Library indexing, the activity ledger, and resumable cleanup. Deletion plans
//  are written before the first file moves; if the app is interrupted, the next
//  refresh resumes the same plan instead of losing track of it.
//

import Foundation
import IyanZignCore

private struct IZCleanupManifest: Codable, Sendable {
    var remainingPaths: [String]
    var reclaimedBytes: Int64
}

extension IZAppModel {
    /// Re-index both local artifact directories.
    func refreshLibraryArtifacts() async {
        let pairs = artifactURLs(in: IZAppPaths.downloadsDirectory, origin: .downloaded)
            + artifactURLs(in: IZAppPaths.importsDirectory, origin: .imported)
        var indexed: [IZLibraryArtifact] = []
        for start in stride(from: 0, to: pairs.count, by: 4) {
            let end = min(start + 4, pairs.count)
            let batch = Array(pairs[start..<end])
            await withTaskGroup(of: IZLibraryArtifact.self) { group in
                for (url, origin) in batch {
                    group.addTask {
                        await IZArtifactIndexer.shared.inspect(url, origin: origin)
                    }
                }
                for await artifact in group {
                    indexed.append(artifact)
                }
            }
        }
        libraryArtifacts = indexed.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    /// Artifacts for one library segment.
    func artifacts(in segment: IZLibrarySegment) -> [IZLibraryArtifact] {
        switch segment {
        case .signed:
            return []
        case .downloaded:
            return libraryArtifacts.filter { $0.origin == .downloaded }
        case .imported:
            return libraryArtifacts.filter { $0.origin == .imported }
        }
    }

    /// Append one event and keep the timeline bounded.
    func recordActivity(
        kind: IZActivityEvent.Kind,
        title: String,
        detail: String,
        succeeded: Bool = true
    ) {
        activityEvents.insert(
            IZActivityEvent(
                kind: kind,
                title: title,
                detail: detail,
                succeeded: succeeded
            ),
            at: 0
        )
        activityEvents = Array(activityEvents.prefix(120))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(activityEvents) {
            UserDefaults.standard.set(data, forKey: Self.activityKey)
        }
    }

    /// Clear every recorded activity event.
    func clearActivity() {
        activityEvents.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.activityKey)
    }

    /// Delete specific artifacts, ignoring paths outside the managed folders.
    func removeArtifacts(_ identifiers: Set<String>) {
        var reclaimed: Int64 = 0
        for identifier in identifiers {
            let url = URL(fileURLWithPath: identifier)
            guard isManagedArtifact(url) else {
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            do {
                try FileManager.default.removeItem(at: url)
                reclaimed += size
            } catch {
                recordActivity(
                    kind: .failure,
                    title: "Could not remove \(url.lastPathComponent)",
                    detail: IZDiagnostics.describe(error),
                    succeeded: false
                )
            }
        }
        libraryArtifacts.removeAll { identifiers.contains($0.id) }
        if reclaimed > 0 {
            let formatted = ByteCountFormatter.string(fromByteCount: reclaimed, countStyle: .file)
            recordActivity(kind: .cleanup, title: "Removed selected artifacts", detail: formatted)
            statusMessage = "Reclaimed \(formatted)."
        }
    }

    /// Send an imported package to the signing tray.
    func queueArtifactForSigning(_ artifact: IZLibraryArtifact) {
        guard artifact.isPackage else {
            statusMessage = "Only an application package can enter the signing tray."
            return
        }
        enqueuePackage(at: artifact.url)
        recordActivity(
            kind: .importFile,
            title: "Queued \(artifact.displayName)",
            detail: artifact.bundleIdentifier ?? artifact.url.lastPathComponent
        )
    }

    /// Count and size of files a cleanup would remove.
    var cleanupCandidates: (count: Int, bytes: Int64) {
        let paths = cleanupPlan()
        let sizes = paths.reduce(into: Int64(0)) { total, path in
            let url = URL(fileURLWithPath: path)
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        }
        return (paths.count, sizes)
    }

    /// Remove superseded signed outputs and duplicate package copies.
    func cleanupSuperseded() async {
        let plan = cleanupPlan()
        guard !plan.isEmpty else {
            statusMessage = "No superseded or duplicate packages were found."
            return
        }
        let manifest = IZCleanupManifest(remainingPaths: plan, reclaimedBytes: 0)
        guard write(manifest) else {
            statusMessage = "Cleanup could not record its plan."
            return
        }
        await resumeInterruptedCleanup()
    }

    /// Resume a cleanup that was interrupted after at least one deletion.
    func resumeInterruptedCleanup() async {
        guard var manifest = readManifest() else {
            return
        }
        var removed = 0
        while let path = manifest.remainingPaths.first {
            manifest.remainingPaths.removeFirst()
            let url = URL(fileURLWithPath: path)
            if isManagedArtifact(url), FileManager.default.fileExists(atPath: path) {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                    .map(Int64.init) ?? 0
                do {
                    try FileManager.default.removeItem(at: url)
                    manifest.reclaimedBytes += size
                    removed += 1
                } catch {
                    recordActivity(
                        kind: .failure,
                        title: "Cleanup skipped \(url.lastPathComponent)",
                        detail: IZDiagnostics.describe(error),
                        succeeded: false
                    )
                }
            }
            guard write(manifest) else {
                break
            }
        }
        try? FileManager.default.removeItem(at: cleanupManifestURL)
        await refreshLibraryArtifacts()
        if removed > 0 {
            let formatted = ByteCountFormatter.string(
                fromByteCount: manifest.reclaimedBytes,
                countStyle: .file
            )
            recordActivity(
                kind: .cleanup,
                title: "Cleaned \(removed) package(s)",
                detail: "Reclaimed \(formatted)."
            )
            statusMessage = "Cleanup reclaimed \(formatted)."
        }
    }

    // MARK: - Private

    private func artifactURLs(in directory: URL, origin: IZLibraryOrigin) -> [(URL, IZLibraryOrigin)] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { ($0, origin) }
    }

    private func cleanupPlan() -> [String] {
        let artifacts = libraryArtifacts.filter { $0.origin == .downloaded && $0.isPackage }
        var doomed: Set<String> = []
        let retained = Set(signedRecords.map(\.packagePath))
        for artifact in artifacts where artifact.url.lastPathComponent.hasPrefix("signed-") {
            if !retained.contains(artifact.url.path) {
                doomed.insert(artifact.url.path)
            }
        }
        let grouped = Dictionary(grouping: artifacts.compactMap { artifact -> (String, IZLibraryArtifact)? in
            guard let bundle = artifact.bundleIdentifier else {
                return nil
            }
            return (bundle.lowercased(), artifact)
        }, by: { $0.0 })
        for (_, entries) in grouped where entries.count > 1 {
            let sorted = entries.map(\.1).sorted { $0.modifiedAt > $1.modifiedAt }
            for duplicate in sorted.dropFirst() {
                doomed.insert(duplicate.url.path)
            }
        }
        return Array(doomed).sorted()
    }

    private func isManagedArtifact(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let roots = [IZAppPaths.downloadsDirectory, IZAppPaths.importsDirectory]
            .map { $0.standardizedFileURL.path + "/" }
        return roots.contains { path.hasPrefix($0) }
    }

    private var cleanupManifestURL: URL {
        IZAppPaths.containerRoot.appendingPathComponent(Self.cleanupManifestName)
    }

    private func readManifest() -> IZCleanupManifest? {
        guard let data = try? Data(contentsOf: cleanupManifestURL) else {
            return nil
        }
        return try? JSONDecoder().decode(IZCleanupManifest.self, from: data)
    }

    private func write(_ manifest: IZCleanupManifest) -> Bool {
        guard let data = try? JSONEncoder().encode(manifest) else {
            return false
        }
        do {
            try data.write(to: cleanupManifestURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

extension IZAppModel {
    /// Put a retained signed package back into the signing tray.
    func requeueSignedRecord(_ record: IZSignedApplicationRecord) {
        let package = URL(fileURLWithPath: record.packagePath)
        guard FileManager.default.fileExists(atPath: package.path) else {
            statusMessage = "The retained package is no longer on this device."
            recordActivity(
                kind: .failure,
                title: "Renewal unavailable",
                detail: record.displayName,
                succeeded: false
            )
            return
        }
        enqueuePackage(at: package)
        recordActivity(kind: .sign, title: "Re-queued \(record.displayName)", detail: record.bundleIdentifier)
    }

    /// Remove a retained signing record and optionally its package.
    func removeSignedRecord(_ record: IZSignedApplicationRecord, deletePackage: Bool) {
        signedRecords.removeAll { $0.id == record.id }
        if deletePackage {
            let url = URL(fileURLWithPath: record.packagePath)
            if isManagedArtifact(url) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        persistSignedRecordsFromLibrary()
        recordActivity(
            kind: .remove,
            title: "Removed \(record.displayName)",
            detail: record.bundleIdentifier
        )
        Task {
            await refreshLibraryArtifacts()
        }
    }

    private func persistSignedRecordsFromLibrary() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(signedRecords) {
            UserDefaults.standard.set(data, forKey: Self.recordsKey)
        }
    }
}
