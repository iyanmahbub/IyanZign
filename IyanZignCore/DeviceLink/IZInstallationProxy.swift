//
//  IZInstallationProxy.swift
//  IyanZignCore
//
//  Package installation service. The service accepts a property-list command on
//  a length-prefixed channel and answers with a stream of progress records that
//  ends with `Complete`. Errors arrive as a record carrying `Error` and
//  `ErrorDescription`.
//

import Foundation

/// Installation and inventory client for the device.
public actor IZInstallationProxy {
    /// One progress record emitted by the service.
    public struct Progress: Sendable, Equatable {
        /// Human-readable stage reported by the service.
        public let status: String
        /// Completion percentage when the service reports one.
        public let percentComplete: Int?

        public init(status: String, percentComplete: Int?) {
            self.status = status
            self.percentComplete = percentComplete
        }

        /// Whether the service finished the operation.
        public var isFinished: Bool {
            status == "Complete" || (percentComplete ?? 0) >= 100
        }
    }

    private let socket: IZSocket

    /// Wrap an already-open channel to the installation service.
    public init(socket: IZSocket) {
        self.socket = socket
    }

    /// Install a package that already exists on the device.
    public func install(
        packagePath: String,
        progress: @Sendable (Progress) -> Void = { _ in }
    ) async throws {
        try await send([
            "Command": "Install",
            "PackagePath": packagePath,
            "ClientOptions": ["PackageType": "Developer"]
        ])
        try await drain(progress: progress)
    }

    /// Upgrade an installed application from a staged package.
    public func upgrade(
        packagePath: String,
        progress: @Sendable (Progress) -> Void = { _ in }
    ) async throws {
        try await send([
            "Command": "Upgrade",
            "PackagePath": packagePath,
            "ClientOptions": ["PackageType": "Developer"]
        ])
        try await drain(progress: progress)
    }

    /// Remove an installed application.
    public func uninstall(bundleIdentifier: String) async throws {
        try await send(["Command": "Uninstall", "ApplicationIdentifier": bundleIdentifier])
        try await drain(progress: { _ in })
    }

    /// Enumerate installed applications and their bundle paths.
    public func installedApplications() async throws -> [String: String] {
        try await send(["Command": "Lookup", "ClientOptions": ["ApplicationType": "Any"]])
        var inventory: [String: String] = [:]
        while true {
            let record = try await receiveRecord()
            if let error = record["Error"] as? String {
                throw IZError.runtime("inventory lookup failed: \(error)")
            }
            if let applications = record["LookupResult"] as? [String: Any] {
                for (identifier, value) in applications {
                    guard let entry = value as? [String: Any] else { continue }
                    inventory[identifier] = entry["Path"] as? String ?? ""
                }
                return inventory
            }
            if record["Status"] as? String == "Complete" {
                return inventory
            }
        }
    }

    /// Close the channel.
    public func close() {
        socket.close()
    }

    // MARK: - Private

    private func drain(progress: @Sendable (Progress) -> Void) async throws {
        while true {
            let record = try await receiveRecord()
            if let error = record["Error"] as? String {
                let description = record["ErrorDescription"] as? String ?? error
                throw IZError.runtime("installation service rejected the request: \(description)")
            }
            let status = record["Status"] as? String ?? "Unknown"
            let percent = record["PercentComplete"] as? Int
            let update = Progress(status: status, percentComplete: percent)
            progress(update)
            if update.isFinished {
                return
            }
        }
    }

    private func send(_ command: [String: Any]) async throws {
        let body = try PropertyListSerialization.data(fromPropertyList: command, format: .xml, options: 0)
        var packet = IZBinaryWriter()
        packet.append(UInt32(body.count))
        packet.append(body)
        try await socket.send(packet.data)
    }

    private func receiveRecord() async throws -> [String: Any] {
        let header = try await socket.receive(exactly: 4)
        var reader = IZBinaryReader(data: header)
        let length = Int(try reader.readUInt32())
        guard length > 0, length <= 8_388_608 else {
            throw IZError.protocolViolation("installation record length \(length) is out of range")
        }
        let body = try await socket.receive(exactly: length)
        guard let record = try PropertyListSerialization.propertyList(from: body, format: nil)
            as? [String: Any] else {
            throw IZError.protocolViolation("installation record is not a property-list dictionary")
        }
        return record
    }
}
