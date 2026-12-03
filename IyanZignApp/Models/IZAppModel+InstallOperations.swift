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
            pendingInstallRequests.append(
                PendingInstall(key: key, entry: entry, offer: offer)
            )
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

    /// Mark one install complete and publish the resulting application list.
    ///
    /// The record is returned so the caller keeps a single local copy instead of
    /// re-reading the dictionary it just wrote.
    @discardableResult
    private func finishInstall(
        key: String,
        package: URL,
        app: IZVirtualApp,
        version: String,
        previousVersion: String?
    ) async -> IZInstallOperation {
        var record = operation(for: key)
        record.phase = .succeeded
        record.stage = .ready
        record.progress = 1
        record.detail = "Installed"
        record.resultURL = package
        installOperations[key] = record
        applications = await runtime.installedApplications()
        publishSharedState()
        if let previousVersion {
            updatePreferences.record(
                bundleIdentifier: app.sourceBundleIdentifier,
                displayName: app.displayName,
                from: previousVersion,
                to: version
            )
        }
        return record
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
        var record = operation(for: key)
        record.phase = .running
        record.stage = .downloading
        record.detail = "Preparing download"
        installOperations[key] = record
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
            record = operation(for: key)
            record.stage = .signing
            record.progress = 0.82
            record.detail = "Verifying package"
            installOperations[key] = record
            try await verifyDownloadedPackage(package, offer: offer)
            record.stage = .installing
            record.progress = 0.92
            record.detail = "Installing"
            installOperations[key] = record
            let app = try await runtime.install(package: package)
            record = await finishInstall(
                key: key,
                package: package,
                app: app,
                version: offer.version.version,
                previousVersion: previousVersion
            )
            statusMessage = "Installed \(app.displayName) \(offer.version.version)."
        } catch is CancellationError {
            markCancelled(key)
        } catch {
            record = operation(for: key)
            record.phase = .failed
            record.stage = .failed
            record.detail = IZDiagnostics.describe(error)
            installOperations[key] = record
            statusMessage = record.detail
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
    var transferSummary: TransferSummary {
        let active = installOperations.values.filter { $0.phase.isActive }
        let progress: Double
        if active.isEmpty {
            progress = 0
        } else {
            progress = active.reduce(0) { $0 + min(max($1.progress, 0), 1) } / Double(active.count)
        }
        let signing = installOperations.values.filter {
            $0.phase.isActive && $0.stage == .signing
        }.count
        return TransferSummary(active: active.count, progress: progress, signing: signing)
    }
}

/// Everything the floating progress pill needs in one value.
struct TransferSummary {
    /// Operations that are queued, downloading, or signing.
    let active: Int
    /// Aggregate progress across the active operations, zero through one.
    let progress: Double
    /// Operations currently waiting on a signing step.
    let signing: Int
}
