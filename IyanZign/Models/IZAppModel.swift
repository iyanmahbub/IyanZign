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
    var route: IZRoute = .discover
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
    /// Signing identity label loaded from the vault, when one is available.
    var signingIdentity: String?

    private let runtime: IZVirtualRuntime
    private let tunnel: IZLoopbackTunnel
    private let healer: IZAutoHealer
    private let backup: IZBackupManager
    private let downloader = IZPackageDownloader()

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
        applications = await runtime.installedApplications()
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
        isBusy = true
        defer { isBusy = false }
        let target = IZJITTarget(
            device: IZJITDevice(udid: "current", name: "Paired device"),
            bundleIdentifier: applications.first?.bundleIdentifier ?? "com.iyanzign.app"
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
        isBusy = true
        defer { isBusy = false }
        statusMessage = "Downloading \(entry.app.name) \(version.version)."
        do {
            let package = try await downloader.download(version.downloadURL, named: entry.app.packageName)
            statusMessage = "Installing \(entry.app.name) \(version.version)."
            let app = try await runtime.install(package: package)
            applications = await runtime.installedApplications()
            publishSharedState()
            statusMessage = "Installed \(app.displayName) \(version.version)."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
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

    // MARK: - Private

    /// Mirror the state the extensions read.
    private func publishSharedState() {
        IZSharedStatePublisher.publish(
            applicationCount: applications.count,
            tunnelActive: tunnelActive
        )
    }
}
