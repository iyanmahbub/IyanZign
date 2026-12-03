//
//  IZUsbmuxClient.swift
//  IyanZignCore
//
//  Wireless device discovery and port forwarding through the local mux daemon.
//  The daemon speaks a length-prefixed property-list protocol: a little-endian
//  header followed by an XML property list. `ListDevices` enumerates paired
//  devices; `Connect` turns the same socket into a raw byte channel to a port on
//  the device.
//

import Foundation

/// Client for the local device multiplexer.
public actor IZUsbmuxClient {
    /// One paired device as the multiplexer reports it.
    public struct Device: Sendable, Equatable, Identifiable {
        /// Multiplexer handle used by `Connect`.
        public let id: Int
        /// Device identifier.
        public let serialNumber: String
        /// `USB` or `Network`.
        public let connectionType: String
        /// Numeric product identifier.
        public let productIdentifier: Int
        /// Marketing name reported by the device.
        public let deviceName: String

        /// Whether the device is reachable over the local network.
        public var isWireless: Bool {
            connectionType.caseInsensitiveCompare("Network") == .orderedSame
        }
    }

    /// Port the local multiplexer always listens on.
    public static let multiplexerPort: UInt16 = 27_015
    /// Port the lockdown daemon listens on for a paired device.
    public static let lockdownPort: UInt16 = 62_078

    private static let protocolVersion: UInt32 = 4
    private static let plistMessage: UInt32 = 8

    private let socketProvider: @Sendable () throws -> IZSocket
    private var nextTag = 1

    /// Create a client that talks to `host:port`, 127.0.0.1:27015 by default.
    public init(
        socketProvider: @escaping @Sendable () throws -> IZSocket = {
            try IZSocket(host: "127.0.0.1", port: IZUsbmuxClient.multiplexerPort)
        }
    ) {
        self.socketProvider = socketProvider
    }

    /// Enumerate every paired device the multiplexer knows about.
    public func listDevices() async throws -> [Device] {
        let socket = try socketProvider()
        defer { socket.close() }
        try await socket.open()
        let tag = claimTag()
        try await send(
            ["MessageType": "ListDevices", "ClientVersionString": "1.0", "ProgName": "IyanZign",
             "kLibUSBMuxVersion": 3],
            tag: tag,
            on: socket
        )
        let reply = try await receive(on: socket)
        guard (reply.body["MessageType"] as? String) == "Result" else {
            throw IZError.protocolViolation("multiplexer did not answer ListDevices with Result")
        }
        if let number = reply.body["Number"] as? Int, number != 0 {
            throw IZError.transport("ListDevices rejected with code \(number)")
        }
        let raw = reply.body["DeviceList"] as? [[String: Any]] ?? []
        return raw.compactMap { entry in
            let properties = entry["Properties"] as? [String: Any] ?? [:]
            guard let handle = entry["DeviceID"] as? Int else { return nil }
            return Device(
                id: handle,
                serialNumber: properties["SerialNumber"] as? String ?? "",
                connectionType: properties["ConnectionType"] as? String ?? "USB",
                productIdentifier: properties["ProductID"] as? Int ?? 0,
                deviceName: properties["DeviceName"] as? String ?? ""
            )
        }
    }

    /// Open a raw byte channel to `port` on the device behind `deviceID`.
    public func connect(deviceID: Int, port: UInt16) async throws -> IZSocket {
        let socket = try socketProvider()
        do {
            try await socket.open()
            let tag = claimTag()
            let networkPort = Int(UInt16(bigEndian: port))
            try await send(
                ["MessageType": "Connect", "DeviceID": deviceID, "PortNumber": networkPort,
                 "ClientVersionString": "1.0", "ProgName": "IyanZign"],
                tag: tag,
                on: socket
            )
            let reply = try await receive(on: socket)
            guard (reply.body["MessageType"] as? String) == "Result" else {
                throw IZError.protocolViolation("multiplexer did not answer Connect with Result")
            }
            if let number = reply.body["Number"] as? Int, number != 0 {
                throw IZError.transport("Connect to port \(port) rejected with code \(number)")
            }
            return socket
        } catch {
            socket.close()
            throw error
        }
    }

    // MARK: - Framing

    private func claimTag() -> Int {
        defer { nextTag = nextTag == Int(Int32.max) ? 1 : nextTag + 1 }
        return nextTag
    }

    private func send(_ body: [String: Any], tag: Int, on socket: IZSocket) async throws {
        let payload = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        var header = Data()
        header.append(littleEndian: UInt32(16 + payload.count))
        header.append(littleEndian: Self.protocolVersion)
        header.append(littleEndian: Self.plistMessage)
        header.append(littleEndian: UInt32(tag))
        var packet = header
        packet.append(payload)
        try await socket.send(packet)
    }

    private func receive(on socket: IZSocket) async throws -> (tag: Int, body: [String: Any]) {
        let header = try await socket.receive(exactly: 16)
        var reader = IZBinaryReader(data: header)
        _ = try readLittleEndian(&reader)
        _ = try readLittleEndian(&reader)
        _ = try readLittleEndian(&reader)
        let tag = Int(try readLittleEndian(&reader))
        let length = Int(UInt32(littleEndianBytes: header.prefix(4)))
        guard length >= 16 else {
            throw IZError.protocolViolation("multiplexer reported an impossible packet length \(length)")
        }
        let payload = try await socket.receive(exactly: length - 16)
        guard let body = try PropertyListSerialization.propertyList(from: payload, format: nil)
            as? [String: Any] else {
            throw IZError.protocolViolation("multiplexer packet is not a property-list dictionary")
        }
        return (tag, body)
    }

    private func readLittleEndian(_ reader: inout IZBinaryReader) throws -> UInt32 {
        let raw = try reader.readBytes(4)
        return UInt32(raw[0]) | UInt32(raw[1]) << 8 | UInt32(raw[2]) << 16 | UInt32(raw[3]) << 24
    }
}

extension Data {
    /// Append a 32-bit integer in little-endian order.
    mutating func append(littleEndian value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}

extension UInt32 {
    /// Decode a little-endian 32-bit integer from a four-byte slice.
    init(littleEndianBytes bytes: Data) {
        let octets = [UInt8](bytes)
        self = octets.count >= 4
            ? UInt32(octets[0]) | UInt32(octets[1]) << 8 | UInt32(octets[2]) << 16 | UInt32(octets[3]) << 24
            : 0
    }
}
