//
//  IZAppModel.swift
//  IyanZign
//
//  Interface state. Every long-running operation is delegated to an engine actor
//  and only the resulting values are published here, so the interface never owns
//  a socket, a signature, or a file handle.
//

import Foundation
import IyanZignCore
import IyanZignShared
import Observation
import SwiftUI

@MainActor
@Observable
final class IZAppModel {
    /// Selected destination.
    var route: IZRoute = .home
    /// One-line status shown under the toolbar.
    var statusMessage = "Ready."
    /// Whether an operation is running.
    var isBusy = false
    /// Whether the loopback tunnel reports an active connection.
    var tunnelActive = false
    /// Applications installed in the virtual runtime.
    var applications: [IZVirtualApp] = []
    /// Human-readable stage of the last just-in-time attempt.
    var jitStatus = "Not requested."
    /// Packages waiting for the bulk signing tray.
    var signingQueue: [IZSigningQueueItem] = []
    /// Shared update policy and recently installed update history.
    let updatePreferences = IZUpdatePreferences.shared
    /// Live state for each morphing install control, keyed by release identifier.
    var installOperations: [String: IZInstallOperation] = [:]
    /// Downloaded and imported artifacts shown by the library.
    var libraryArtifacts: [IZLibraryArtifact] = []
    /// Newest-first activity timeline.
    var activityEvents: [IZActivityEvent] = []
    /// Saved pre-flight configurations.
    var signingPresets: [IZSigningPreset] = [.standard]
    /// Cancellation handles for in-flight install operations.
    @ObservationIgnored
    var installTasks: [String: Task<Void, Never>] = [:]
    /// Requests waiting for one of the two transfer slots.
    @ObservationIgnored
    var pendingInstallRequests: [PendingInstall] = []
    /// Maximum concurrent download/install pipelines.
    static let installConcurrencyLimit = 2
    /// Signed packages retained for one-tap renewal.
    var signedRecords: [IZSignedApplicationRecord] = []
    /// Quick action the root scene should perform next.
    var quickAction: IZQuickAction?
    /// A certificate archive waiting for its password.
    var pendingCertificateURL: URL?
    /// Source address a shared link handed over, waiting for the Sources screen.
    var pendingSharedSource: URL?

    /// Runtime engine shared by the library and the import queue.
    let runtime: IZVirtualRuntime
    private let tunnel: IZLoopbackTunnel
    private let healer: IZAutoHealer
    private let backup: IZBackupManager
    let downloader = IZPackageDownloader()
    /// Preference key that retains the signed-package ledger.
    static let recordsKey = "IZSignedApplicationRecords"
    /// Preference key that retains the activity timeline.
    static let activityKey = "IZLibraryActivity"
    /// File that records an interrupted cleanup.
    static let cleanupManifestName = "cleanup-manifest.json"
    /// Preference key that retains signing presets.
    static let presetsKey = "IZSigningPresets"

    init() {
        let root = IZAppPaths.runtimeRoot
        self.runtime = IZVirtualRuntime(configuration: IZVirtualRuntime.Configuration(root: root))
        self.tunnel = IZLoopbackTunnel()
        self.backup = IZBackupManager()
        self.healer = IZAutoHealer(
            mounter: IZUnpairedImageMounter(),
            debugger: IZUnpairedDebugAttacher()
        )
        statusMessage = IZAppPaths.summary
        signedRecords = Self.decodeRecords(UserDefaults.standard.data(forKey: Self.recordsKey))
        activityEvents = Self.decodeActivity(UserDefaults.standard.data(forKey: Self.activityKey))
        signingPresets = Self.decodePresets(UserDefaults.standard.data(forKey: Self.presetsKey))
    }

    /// Route an inbound link or file.
    func open(_ url: URL) {
        if url.isFileURL {
            guard let destination = IZDeepLink.route(forFileAt: url) else {
                statusMessage = "Ignored \(url.lastPathComponent)."
                return
            }
            route = destination
            statusMessage = "Selected \(url.lastPathComponent)."
            return
        }
        guard let link = IZDeepLink(url: url) else {
            statusMessage = "Ignored a link that belongs to another application."
            return
        }
        route = link.route
        if let bundle = link.bundleIdentifier {
            statusMessage = "Focused \(bundle)."
        }
    }

    /// Reload the library and publish the result to the shared container.
    func refresh() async {
        isBusy = true
        defer { isBusy = false }
        await drainInbox()
        applications = await runtime.installedApplications()
        await refreshLibraryArtifacts()
        await resumeInterruptedCleanup()
        publishSharedState()
        statusMessage = applications.isEmpty
            ? "No applications are installed in the virtual runtime yet."
            : "\(applications.count) application(s) in the virtual runtime."
    }

    /// Start the loopback tunnel.
    func startTunnel() async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await tunnel.start()
            tunnelActive = true
            publishSharedState()
            statusMessage = "Tunnel started."
        } catch {
            tunnelActive = false
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Stop the loopback tunnel.
    func stopTunnel() async {
        await tunnel.stop()
        tunnelActive = false
        publishSharedState()
        statusMessage = "Tunnel stopped."
    }

    /// Ask the healer for just-in-time compilation.
    func enableJIT() async {
        let bundle = applications.first?.bundleIdentifier ?? "com.iyanzign.app"
        await enableJIT(for: bundle)
    }

    /// Ask the healer for just-in-time compilation on a specific bundle.
    func enableJIT(for bundleIdentifier: String) async {
        isBusy = true
        defer { isBusy = false }
        let target = IZJITTarget(
            device: IZJITDevice(udid: "current", name: "Paired device"),
            bundleIdentifier: bundleIdentifier
        )
        do {
            let status = try await healer.enableJIT(for: target)
            jitStatus = status.message
            statusMessage = status.message
        } catch {
            jitStatus = IZDiagnostics.describe(error)
            statusMessage = jitStatus
        }
    }

    /// Download a catalog entry from its source and install it in one step.
    func downloadAndInstall(_ entry: IZCatalogEntry) async {
        guard let version = entry.app.latestVersion else {
            statusMessage = "That entry does not serve a download."
            return
        }
        let oldVersion = installedVersions(of: entry.app.bundleIdentifier?.lowercased() ?? "").first
        isBusy = true
        defer { isBusy = false }
        statusMessage = "Downloading \(entry.app.name) \(version.version)."
        let activityID = UUID().uuidString
        IZOperationActivityCenter.shared.start(
            operationID: activityID,
            operation: "Install",
            subject: entry.app.name,
            stage: "Downloading"
        )
        do {
            let package = try await downloader.download(version.downloadURL, named: entry.app.packageName)
            statusMessage = "Installing \(entry.app.name) \(version.version)."
            IZOperationActivityCenter.shared.update(progress: 0.6, stage: "Installing")
            let app = try await runtime.install(package: package)
            IZOperationActivityCenter.shared.finish(stage: "Installed")
            applications = await runtime.installedApplications()
            publishSharedState()
            if let oldVersion {
                updatePreferences.record(
                    bundleIdentifier: app.sourceBundleIdentifier,
                    displayName: app.displayName,
                    from: oldVersion,
                    to: version.version
                )
            }
            statusMessage = "Installed \(app.displayName) \(version.version)."
        } catch {
            IZOperationActivityCenter.shared.finish(stage: "Failed", failed: true)
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Download one chosen release from one source and install it.
    func downloadVersion(_ offer: IZCatalogVersionOffer) async {
        let oldVersion = installedVersions(of: offer.app.bundleIdentifier?.lowercased() ?? "").first
        isBusy = true
        defer { isBusy = false }
        statusMessage = "Downloading \(offer.app.name) \(offer.version.version)."
        do {
            let package = try await downloader.download(offer.version.downloadURL, named: offer.app.packageName)
            statusMessage = "Installing \(offer.app.name) \(offer.version.version)."
            let app = try await runtime.install(package: package)
            applications = await runtime.installedApplications()
            publishSharedState()
            if let oldVersion {
                updatePreferences.record(
                    bundleIdentifier: app.sourceBundleIdentifier,
                    displayName: app.displayName,
                    from: oldVersion,
                    to: offer.version.version
                )
            }
            statusMessage = "Installed \(app.displayName) \(offer.version.version)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Drain packages the share sheet deposited into the shared inbox and run
    /// any actions Shortcuts queued while the app was closed.
    func drainInbox() async {
        let items = IZAppGroupStore.inbox()
        for item in items {
            guard let container = IZAppGroup.containerURL else { continue }
            let url = container.appendingPathComponent(item.relativePath)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            await importDroppedFile(url)
        }
        if !items.isEmpty {
            IZAppGroupStore.clearInbox()
        }
        for intent in IZAppGroupStore.pendingIntents() {
            switch intent.action {
            case .sign:
                if let path = intent.packagePath {
                    let url = URL(fileURLWithPath: path)
                    if FileManager.default.fileExists(atPath: url.path) {
                        await importDroppedFile(url)
                    }
                }
            case .enableJIT:
                await enableJIT(for: intent.bundleIdentifier ?? "")
            case .checkUpdates:
                route = .library
            case .refreshSources:
                route = .sources
            }
        }
        IZAppGroupStore.clearIntents()
        if pendingSharedSource != nil {
            route = .sources
            statusMessage = "A shared source is waiting to be added."
        }
    }

    /// Installed applications whose catalog entry serves a release the copy on
    /// this device does not carry.
    func availableUpdates(in catalog: IZCatalog) -> [IZCatalogEntry] {
        catalog.entries.filter { entry in
            guard let bundle = entry.app.bundleIdentifier?.lowercased(),
                  let served = entry.app.latestVersion?.version,
                  updatePreferences.isApplicationEnabled(bundle),
                  updatePreferences.isSourceEnabled(entry.app.source.id),
                  !updatePreferences.isSkipped(version: served, bundleIdentifier: bundle) else {
                return false
            }
            return installedVersions(of: bundle).contains { installed in
                guard let left = IZSemanticVersion(installed), let right = IZSemanticVersion(served) else {
                    return installed.compare(served, options: .numeric) == .orderedAscending
                }
                return left < right
            }
        }
    }

    /// Update every supplied entry in order, recording history as each succeeds.
    func updateAll(_ entries: [IZCatalogEntry]) async {
        guard !entries.isEmpty else {
            statusMessage = "Every installed application is up to date."
            return
        }
        for entry in entries {
            await downloadAndInstall(entry)
        }
        statusMessage = "Finished \(entries.count) update(s)."
    }

    /// Versions on disk for every copy of `bundle`, read from the bundles.
    func installedVersions(of bundle: String) -> [String] {
        applications
            .filter { $0.sourceBundleIdentifier.lowercased() == bundle }
            .compactMap { app in
                let path = IZAppPaths.runtimeRoot.appendingPathComponent(app.bundlePath)
                return try? IZBundleFacts(bundle: path).version
            }
    }

    /// Install a package into the virtual runtime.
    func install(package: URL) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let app = try await runtime.install(package: package)
            applications = await runtime.installedApplications()
            publishSharedState()
            statusMessage = "Installed \(app.displayName)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Clone an application into an isolated container.
    func clone(_ app: IZVirtualApp, copyContainer: Bool) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let clone = try await runtime.clone(app, copyContainer: copyContainer)
            applications = await runtime.installedApplications()
            publishSharedState()
            statusMessage = "Created \(clone.displayName)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Prepare an isolated launch plan and load its optional payload.
    func launch(_ app: IZVirtualApp) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let plan = try await runtime.launchPlan(for: app)
            _ = try await runtime.loadPayload(of: app)
            statusMessage = "Prepared \(app.displayName) with \(plan.keychainAccessGroup)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Remove an application and its isolated data.
    func remove(_ app: IZVirtualApp) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await runtime.remove(app)
            applications = await runtime.installedApplications()
            publishSharedState()
            statusMessage = "Removed \(app.displayName)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Export an encrypted backup of the runtime state.
    func exportBackup(to url: URL, password: String) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let item = try await backup.containerItem(for: IZAppPaths.runtimeRoot, name: "VirtualRuntime")
            try await backup.export(
                [item],
                deviceIdentifier: "local",
                password: password,
                to: url
            )
            statusMessage = "Backup written to \(url.lastPathComponent)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Download a resolved package and place it in the signing tray.
    func downloadDirectPackage(_ url: URL) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let name = url.lastPathComponent.isEmpty ? "package.ipa" : url.lastPathComponent
            let package = try await downloader.download(url, named: name)
            enqueuePackage(at: package)
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Resolve a pasted address for the Direct Link Import Bar.
    func resolveDirectLink(_ text: String) async -> IZDirectLinkResolution {
        do {
            return try await IZDirectLinkResolver().resolve(text)
        } catch {
            statusMessage = IZDiagnostics.describe(error)
            return .unknown
        }
    }

    /// Produce a permanent-trust package in the downloads directory.
    func exportPermanentPackage(from package: URL) async -> URL? {
        isBusy = true
        defer { isBusy = false }
        let output = IZAppPaths.downloadsDirectory
            .appendingPathComponent("permanent-\(UUID().uuidString)")
            .appendingPathExtension("ipa")
        do {
            let report = try await IZAppSigner().exportCoreTrust(package: package, output: output)
            statusMessage = "Exported \(report.bundleIdentifier) for permanent trust."
            return report.outputURL
        } catch {
            statusMessage = IZDiagnostics.describe(error)
            return nil
        }
    }

    // MARK: - Private

    private static func decodePresets(_ data: Data?) -> [IZSigningPreset] {
        guard let data,
              let presets = try? JSONDecoder().decode([IZSigningPreset].self, from: data),
              !presets.isEmpty else {
            return [.standard]
        }
        return presets
    }

    private static func decodeActivity(_ data: Data?) -> [IZActivityEvent] {
        guard let data else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([IZActivityEvent].self, from: data)) ?? []
    }

    private static func decodeRecords(_ data: Data?) -> [IZSignedApplicationRecord] {
        guard let data else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([IZSignedApplicationRecord].self, from: data)) ?? []
    }

    // MARK: - Shared state

    /// Last catalog the app observed. Kept on the model so background work
    /// (self-heal, renewal, widgets) can resolve a bundle identifier without
    /// reaching into a view's environment.
    var sharedCatalog: IZCatalog = IZCatalog.empty

    /// Mirror the catalog the screens are showing into the model.
    func adopt(_ catalog: IZCatalog) {
        sharedCatalog = catalog
    }

    /// Mirror the state the extensions read.
    func publishSharedState() {
        IZSharedStatePublisher.publish(
            applicationCount: applications.count,
            tunnelActive: tunnelActive
        )
        IZSpotlightIndexer.index(applications)
    }
}

/// One install request waiting for a transfer slot.
///
/// Held as a named type rather than a tuple so the queue can grow a field
/// without every call site changing shape.
struct PendingInstall {
    let key: String
    let entry: IZCatalogEntry
    let offer: IZCatalogVersionOffer
}
