//
//  IZLockdownClient.swift
//  IyanZignCore
//
//  Lockdown session over a device port. Lockdown frames each request as a
//  big-endian length followed by a property list. A session begins with
//  `StartSession` using the pairing identifiers, after which services are opened
//  by label and the caller dials the returned port through the multiplexer.
//

import Foundation

/// Lockdown request and service client.
public actor IZLockdownClient {
    /// Where a started service listens and whether it demands a secure channel.
    public struct ServiceEndpoint: Sendable, Equatable {
        /// Port on the device, in host byte order.
        public let port: UInt16
        /// Whether the service only accepts a TLS channel that presents the host identity.
        public let requiresTLS: Bool

        public init(port: UInt16, requiresTLS: Bool) {
            self.port = port
            self.requiresTLS = requiresTLS
        }
    }

    /// Label reported to the device for every service the engine starts.
    public static let clientLabel = "com.iyanzign.session"

    private let socket: IZSocket
    private var isSessionActive = false

    /// Wrap an already-open channel to the lockdown port.
    public init(socket: IZSocket) {
        self.socket = socket
    }

    /// Whether `StartSession` has succeeded.
    public var sessionActive: Bool {
        isSessionActive
    }

    /// Negotiate a session on behalf of the pairing record.
    public func startSession(record: IZPairingRecord) async throws {
        guard record.isComplete else {
            throw IZError.invalidInput("pairing record is incomplete")
        }
        var request: [String: Any] = [
            "Label": Self.clientLabel,
            "Request": "StartSession",
            "HostID": record.hostID
        ]
        if let systemBUID = record.systemBUID {
            request["SystemBUID"] = systemBUID
        }
        let reply = try await perform(request)
        if let error = reply["Error"] as? String {
            throw IZError.authentication("lockdown rejected the session: \(error)")
        }
        guard let enableSessionSSL = reply["EnableSessionSSL"] as? Bool else {
            throw IZError.protocolViolation("lockdown session reply is missing EnableSessionSSL")
        }
        isSessionActive = true
        if enableSessionSSL {
            IZDiagnostics.log(
                "lockdown requested a secure session; dial with a TLS-first channel",
                category: .network
            )
        }
    }

    /// Query a device value such as `ProductVersion` or `UniqueDeviceID`.
    public func value(for key: String, domain: String? = nil) async throws -> Any? {
        var request: [String: Any] = ["Label": Self.clientLabel, "Request": "GetValue", "Key": key]
        if let domain {
            request["Domain"] = domain
        }
        let reply = try await perform(request)
        if let error = reply["Error"] as? String {
            throw IZError.protocolViolation("GetValue \(key) failed: \(error)")
        }
        return reply["Value"]
    }

    /// Ask the device to start a service and report where it listens.
    public func startService(_ name: String) async throws -> ServiceEndpoint {
        let reply = try await perform([
            "Label": Self.clientLabel,
            "Request": "StartService",
            "Service": name
        ])
        if let error = reply["Error"] as? String {
            throw IZError.authentication("service \(name) refused: \(error)")
        }
        guard let portNumber = reply["Port"] as? NSNumber else {
            throw IZError.protocolViolation("service \(name) reply is missing Port")
        }
        let port = UInt16(bigEndian: portNumber.uint16Value)
        let requiresTLS = (reply["EnableServiceSSL"] as? Bool) ?? false
        return ServiceEndpoint(port: port, requiresTLS: requiresTLS)
    }

    /// Exchange one raw request and return the reply as property-list data.
    ///
    /// Callers that cross an isolation boundary use this form: the dictionary
    /// shape never leaves the actor.
    public func performEncoded(_ request: [String: Any]) async throws -> Data {
        let reply = try await perform(request)
        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: reply,
            format: .xml,
            options: 0
        ) else {
            throw IZError.protocolViolation("lockdown reply could not be encoded")
        }
        return data
    }

    /// Exchange one raw request and return the reply.
    public func perform(_ request: [String: Any]) async throws -> [String: Any] {
        let payload = try PropertyListSerialization.data(fromPropertyList: request, format: .xml, options: 0)
        var packet = IZBinaryWriter()
        packet.append(UInt32(payload.count))
        packet.append(payload)
        try await socket.send(packet.data)

        let header = try await socket.receive(exactly: 4)
        var reader = IZBinaryReader(data: header)
        let length = Int(try reader.readUInt32())
        guard length > 0, length <= 8_388_608 else {
            throw IZError.protocolViolation("lockdown reply length \(length) is out of range")
        }
        let body = try await socket.receive(exactly: length)
        guard let reply = try PropertyListSerialization.propertyList(from: body, format: nil)
            as? [String: Any] else {
            throw IZError.protocolViolation("lockdown reply is not a property-list dictionary")
        }
        return reply
    }

    /// Close the underlying channel.
    public func close() {
        isSessionActive = false
        socket.close()
    }
}
