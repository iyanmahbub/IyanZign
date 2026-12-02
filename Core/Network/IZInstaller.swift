//
//  IZInstaller.swift
//  IyanZignCore
//
//  End-to-end wireless installation: open a lockdown session, stage the package
//  in the device media directory over the file service, then hand the staged
//  path to the installation service and forward its progress.
//

import Foundation

/// Stages and installs signed packages over a paired device link.
public actor IZInstaller {
    /// Summary of one completed installation.
    public struct Report: Sendable, Equatable {
        /// File name used inside the staging directory.
        public let fileName: String
        /// Number of bytes uploaded to the device.
        public let stagedBytes: Int
        /// Wall-clock duration of the upload and installation.
        public let elapsed: Duration

        public init(fileName: String, stagedBytes: Int, elapsed: Duration) {
            self.fileName = fileName
            self.stagedBytes = stagedBytes
            self.elapsed = elapsed
        }
    }

    private let multiplexer: IZUsbmuxClient
    private let stagingDirectory: String

    /// Create an installer that talks to the device through `multiplexer`.
    public init(
        multiplexer: IZUsbmuxClient = IZUsbmuxClient(),
        stagingDirectory: String = IZAFCClient.stagingDirectory
    ) {
        self.multiplexer = multiplexer
        self.stagingDirectory = stagingDirectory
    }

    /// Install a package on `device`, reporting progress as the service emits it.
    public func install(
        package: Data,
        fileName: String,
        device: IZUsbmuxClient.Device,
        record: IZPairingRecord,
        upgrade: Bool = false,
        progress: @Sendable (IZInstallationProxy.Progress) -> Void = { _ in }
    ) async throws -> Report {
        guard fileName.hasSuffix(".ipa") else {
            throw IZError.invalidInput("package name \(fileName) must end in .ipa")
        }
        guard !package.isEmpty else {
            throw IZError.invalidInput("package is empty")
        }
        let started = ContinuousClock.now
        let lockdown = IZLockdownClient(
            socket: try await multiplexer.connect(deviceID: device.id, port: IZUsbmuxClient.lockdownPort)
        )
        do {
            try await lockdown.startSession(record: record)
            let staging = try await service(named: "com.apple.afc", from: lockdown, device: device, record: record)
            let fileClient = IZAFCClient(socket: staging)
            try await fileClient.makeDirectory(stagingDirectory)
            let remotePath = "\(stagingDirectory)/\(fileName)"
            try await fileClient.write(package, to: remotePath)
            await fileClient.close()

            let installChannel = try await service(
                named: "com.apple.mobile.installation_proxy",
                from: lockdown,
                device: device,
                record: record
            )
            let proxy = IZInstallationProxy(socket: installChannel)
            if upgrade {
                try await proxy.upgrade(packagePath: remotePath, progress: progress)
            } else {
                try await proxy.install(packagePath: remotePath, progress: progress)
            }
            await proxy.close()
            await lockdown.close()

            return Report(
                fileName: fileName,
                stagedBytes: package.count,
                elapsed: ContinuousClock.now - started
            )
        } catch {
            await lockdown.close()
            throw IZError.wrap(error, as: IZError.transport)
        }
    }

    /// Remove an installed application.
    public func uninstall(
        bundleIdentifier: String,
        device: IZUsbmuxClient.Device,
        record: IZPairingRecord
    ) async throws {
        let lockdown = IZLockdownClient(
            socket: try await multiplexer.connect(deviceID: device.id, port: IZUsbmuxClient.lockdownPort)
        )
        do {
            try await lockdown.startSession(record: record)
            let channel = try await service(
                named: "com.apple.mobile.installation_proxy",
                from: lockdown,
                device: device,
                record: record
            )
            let proxy = IZInstallationProxy(socket: channel)
            try await proxy.uninstall(bundleIdentifier: bundleIdentifier)
            await proxy.close()
            await lockdown.close()
        } catch {
            await lockdown.close()
            throw IZError.wrap(error, as: IZError.transport)
        }
    }

    // MARK: - Private

    private func service(
        named name: String,
        from lockdown: IZLockdownClient,
        device: IZUsbmuxClient.Device,
        record: IZPairingRecord
    ) async throws -> IZSocket {
        let endpoint = try await lockdown.startService(name)
        guard !endpoint.requiresTLS else {
            throw IZError.unsupported(
                "service \(name) demands a secure channel; unlock the device and re-pair the link"
            )
        }
        let socket = try await multiplexer.connect(deviceID: device.id, port: endpoint.port)
        // The pairing record is validated once per installation so a rotated
        // record fails before the first byte is uploaded.
        guard record.isComplete else {
            socket.close()
            throw IZError.invalidInput("pairing record is incomplete")
        }
        return socket
    }
}
