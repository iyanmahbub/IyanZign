//
//  IZAppModel+InstallOperations.swift
//  IyanZign
//
//  Deterministic per-release install state. Each control owns its lifecycle,
//  progress, cancellation, and cleanup; one failed transfer never blocks the
//  rest of the catalog.
//

import Foundation
import IyanZignCore

extension IZAppModel {
    /// Stable key for a release selected in the interface.
    static func operationKey(for offer: IZCatalogVersionOffer) -> String {
        offer.id
    }

    /// Stable key for the preferred release of an entry.
    static func operationKey(for entry: IZCatalogEntry) -> String {
        guard let version = entry.app.latestVersion else {
            return entry.id
        }
        return IZCatalogVersionOffer(app: entry.app, version: version).id
    }

    /// Snapshot used by a control.
    func operation(for key: String) -> IZInstallOperation {
        installOperations[key] ?? IZInstallOperation()
    }

    /// Start downloading and installing `offer`.
    func startInstall(entry: IZCatalogEntry, offer: IZCatalogVersionOffer) {
        let key = Self.operationKey(for: offer)
        guard !operation(for: key).isActive else {
            return
        }
        installOperations[key] = IZInstallOperation(
            phase: .queued,
            stage: .queued,
            progress: 0,
            detail: "Waiting"
        )
        if runningInstallCount >= Self.installConcurrencyLimit {
            pendingInstallRequests.append((key, entry, offer))
            installOperations[key]?.detail = "Waiting for a transfer slot"
            return
        }
        launch(key: key, entry: entry, offer: offer)
    }

    /// Start the preferred release for `entry`.
    func startInstall(entry: IZCatalogEntry) {
        guard let version = entry.app.latestVersion else {
            statusMessage = "That entry does not serve a download."
            return
        }
        startInstall(entry: entry, offer: IZCatalogVersionOffer(app: entry.app, version: version))
    }

    /// Cancel one operation without touching any other transfer.
    func cancelInstall(for key: String) {
        installTasks[key]?.cancel()
        installTasks[key] = nil
        pendingInstallRequests.removeAll { $0.key == key }
        guard var operation = installOperations[key] else {
            return
        }
        operation.phase = .cancelled
        operation.stage = .failed
        operation.detail = "Cancelled"
        installOperations[key] = operation
        startNextQueuedInstall()
    }

    /// Remove a terminal operation so the control can start again.
    func resetInstall(for key: String) {
        installOperations[key] = nil
    }

    // MARK: - Pipeline

    private func performInstall(
        entry: IZCatalogEntry,
        offer: IZCatalogVersionOffer,
        key: String
    ) async {
        let previousVersion = installedVersions(
            of: offer.app.bundleIdentifier?.lowercased() ?? ""
        ).first
        var operation = operation(for: key)
        operation.phase = .running
        operation.stage = .downloading
        operation.detail = "Preparing download"
        installOperations[key] = operation
        do {
            try Task.checkCancellation()
            try IZStorageBudget(
                at: IZAppPaths.downloadsDirectory,
                requiredBytes: IZStorageBudget.reservation(forPackageBytes: offer.version.sizeInBytes ?? 0)
            ).validate()
            let package = try await downloader.download(
                offer.version.downloadURL,
                named: offer.app.packageName
            ) { [weak self] progress in
                Task { @MainActor in
                    self?.updateDownload(progress, for: key)
                }
            }
            try Task.checkCancellation()
            operation = operation(for: key)
            operation.stage = .signing
            operation.progress = 0.82
            operation.detail = "Verifying package"
            installOperations[key] = operation
            try await verifyDownloadedPackage(package, offer: offer)
            operation.stage = .installing
            operation.progress = 0.92
            operation.detail = "Installing"
            installOperations[key] = operation
            let app = try await runtime.install(package: package)
            applications = await runtime.installedApplications()
            publishSharedState()
            operation.phase = .succeeded
            operation.stage = .ready
            operation.progress = 1
            operation.detail = "Installed"
            operation.resultURL = package
            installOperations[key] = operation
            statusMessage = "Installed \(app.displayName) \(offer.version.version)."
            if let previousVersion {
                updatePreferences.record(
                    bundleIdentifier: app.sourceBundleIdentifier,
                    displayName: app.displayName,
                    from: previousVersion,
                    to: offer.version.version
                )
            }
        } catch is CancellationError {
            markCancelled(key)
        } catch {
            operation = operation(for: key)
            operation.phase = .failed
            operation.stage = .failed
            operation.detail = IZDiagnostics.describe(error)
            installOperations[key] = operation
            statusMessage = operation.detail
        }
        installTasks[key] = nil
        startNextQueuedInstall()
    }

    private var runningInstallCount: Int {
        installOperations.values.filter { $0.phase == .running }.count
    }

    private func launch(key: String, entry: IZCatalogEntry, offer: IZCatalogVersionOffer) {
        installTasks[key] = Task { @MainActor [weak self] in
            await self?.performInstall(entry: entry, offer: offer, key: key)
        }
    }

    private func startNextQueuedInstall() {
        guard runningInstallCount < Self.installConcurrencyLimit,
              !pendingInstallRequests.isEmpty else {
            return
        }
        let next = pendingInstallRequests.removeFirst()
        guard installOperations[next.key]?.phase == .queued else {
            startNextQueuedInstall()
            return
        }
        launch(key: next.key, entry: next.entry, offer: next.offer)
    }

    private func updateDownload(_ progress: IZDownloadProgress, for key: String) {
        guard var operation = installOperations[key],
              operation.phase == .running,
              operation.stage == .downloading else {
            return
        }
        operation.stage = .downloading
        operation.progress = progress.fraction * 0.8
        if progress.totalBytes > 0 {
            operation.detail = "Downloading \(Int(progress.fraction * 100))%"
        } else {
            operation.detail = "Downloading"
        }
        installOperations[key] = operation
    }

    private func verifyDownloadedPackage(_ package: URL, offer: IZCatalogVersionOffer) async throws {
        guard let expected = offer.version.sha256, !expected.isEmpty else {
            return
        }
        let report = try await PackageIntegrityVerifier().verify(fileURL: package, expectedSHA256: expected)
        guard report.matches else {
            throw IZError.signing("the downloaded package does not match the source digest")
        }
    }

    private func markCancelled(_ key: String) {
        guard var operation = installOperations[key] else {
            return
        }
        operation.phase = .cancelled
        operation.stage = .failed
        operation.detail = "Cancelled"
        installOperations[key] = operation
    }
}

extension IZAppModel {
    /// Aggregate state for the floating progress pill.
    ///
    /// Progress is averaged over the active operations only, so one slow
    /// transfer cannot make a finished one look unfinished, and the pill
    /// disappears as soon as every operation settles.
    var transferSummary: (active: Int, progress: Double, signing: Int) {
        let active = installOperations.values.filter { $0.phase.isActive }
        let progress: Double
        if active.isEmpty {
            progress = 0
        } else {
            progress = active.reduce(0) { $0 + min(max($1.progress, 0), 1) } / Double(active.count)
        }
        return (active.count, progress, signingQueue.count)
    }
}
