//
//  IZAFCClient.swift
//  IyanZignCore
//
//  File staging over the Apple File Conduit service. The service exposes the
//  device media directory through a little-endian packet protocol: a forty-byte
//  header followed by a payload, with a status packet closing every operation.
//  Packages are uploaded under `PublicStaging` before the installation service
//  is asked to install them.
//

import Foundation

/// File transfer client for the device media directory.
public actor IZAFCClient {
    /// Directory the installation service installs packages from.
    public static let stagingDirectory = "PublicStaging"

    private static let magic: UInt32 = 0x4146_4306
    private static let headerLength = 40

    private enum Operation: UInt32 {
        case status = 1
        case data = 2
        case removePath = 8
        case makeDirectory = 9
        case fileOpen = 13
        case fileOpenResult = 14
        case fileWrite = 16
        case fileRead = 17
        case fileClose = 20
    }

    private let socket: IZSocket
    private var packetNumber: UInt64 = 0

    /// Wrap an already-open channel to the file service.
    public init(socket: IZSocket) {
        self.socket = socket
    }

    /// Create a directory, tolerating one that already exists.
    public func makeDirectory(_ path: String) async throws {
        var payload = Data(path.utf8)
        payload.append(0)
        do {
            try await transact(.makeDirectory, payload: payload)
        } catch IZError.transport(let detail) where detail.contains("exists") {
            IZDiagnostics.log("directory \(path) already exists", category: .network)
        }
    }

    /// Remove a file or directory.
    public func removeItem(at path: String) async throws {
        try await transact(.removePath, payload: nulTerminated(path))
    }

    /// Upload a buffer to `path`, replacing any existing file.
    public func write(_ data: Data, to path: String) async throws {
        var openPayload = nulTerminated(path)
        var mode = UInt64(0o644)
        withUnsafeBytes(of: &mode) { openPayload.append(contentsOf: $0) }
        let handle = try await openFile(payload: openPayload)
        do {
            try await writeChunks(handle: handle, data: data)
            try await transact(.fileClose, payload: encodedHandle(handle))
        } catch {
            socket.close()
            throw error
        }
    }

    /// Download the complete contents of `path`.
    public func readItem(at path: String) async throws -> Data {
        var openPayload = nulTerminated(path)
        var mode = UInt64(0o644)
        withUnsafeBytes(of: &mode) { openPayload.append(contentsOf: $0) }
        let handle = try await openFile(payload: openPayload)
        var collected = Data()
        while true {
            try await send(.fileRead, payload: encodedHandle(handle, extra: UInt64(1 << 20)))
            let packet = try await receive()
            if packet.operation == Operation.data.rawValue {
                if packet.payload.isEmpty {
                    break
                }
                collected.append(packet.payload)
                continue
            }
            try validateStatus(packet)
            break
        }
        try await transact(.fileClose, payload: encodedHandle(handle))
        return collected
    }

    /// Close the channel.
    public func close() {
        socket.close()
    }

    // MARK: - Private

    private func writeChunks(handle: UInt64, data: Data) async throws {
        let chunkSize = 262_144
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            var payload = encodedHandle(handle)
            payload.append(data[offset..<end])
            try await transact(.fileWrite, payload: payload)
            offset = end
        }
    }

    private func openFile(payload: Data) async throws -> UInt64 {
        try await send(.fileOpen, payload: payload)
        let packet = try await receive()
        guard packet.operation == Operation.fileOpenResult.rawValue, packet.payload.count >= 8 else {
            try validateStatus(packet)
            throw IZError.protocolViolation("file service did not return a handle")
        }
        return decodeHandle(packet.payload)
    }

    private func transact(_ operation: Operation, payload: Data) async throws {
        try await send(operation, payload: payload)
        try validateStatus(try await receive())
    }

    private func validateStatus(_ packet: Packet) throws {
        guard packet.operation == Operation.status.rawValue else {
            throw IZError.protocolViolation("unexpected file service operation \(packet.operation)")
        }
        guard !packet.payload.isEmpty else {
            return
        }
        let message = String(data: packet.payload, encoding: .utf8) ?? "unknown status"
        throw IZError.transport("file service rejected the request: \(message)")
    }

    private struct Packet {
        let operation: UInt32
        let payload: Data
    }

    private func send(_ operation: Operation, payload: Data) async throws {
        packetNumber += 1
        let total = Self.headerLength + payload.count
        var header = Data()
        header.append(littleEndian: Self.magic)
        header.append(littleEndian: UInt32(total))
        header.append(littleEndian: UInt32(total))
        header.append(littleEndian: UInt64(packetNumber))
        header.append(littleEndian: operation.rawValue)
        var packet = header
        packet.append(payload)
        try await socket.send(packet)
    }

    private func receive() async throws -> Packet {
        let header = try await socket.receive(exactly: Self.headerLength)
        let length = UInt32(littleEndianBytes: header.dropFirst(4).prefix(4))
        let operation = UInt32(littleEndianBytes: header.dropFirst(32).prefix(4))
        guard length >= UInt32(Self.headerLength) else {
            return Packet(operation: operation, payload: Data())
        }
        let payload = try await socket.receive(exactly: Int(length) - Self.headerLength)
        return Packet(operation: operation, payload: payload)
    }

    private func nulTerminated(_ path: String) -> Data {
        var payload = Data(path.utf8)
        payload.append(0)
        return payload
    }

    private func encodedHandle(_ handle: UInt64, extra: UInt64 = 0) -> Data {
        var payload = Data()
        payload.append(littleEndian: handle)
        if extra != 0 {
            payload.append(littleEndian: extra)
        }
        return payload
    }

    private func decodeHandle(_ data: Data) -> UInt64 {
        var decoded: UInt64 = 0
        for (index, byte) in data.prefix(8).enumerated() {
            decoded |= UInt64(byte) << (8 * UInt64(index))
        }
        return decoded
    }
}

extension Data {
    /// Append a 64-bit integer in little-endian order.
    mutating func append(littleEndian value: UInt64) {
        for index in 0..<8 {
            append(UInt8((value >> (8 * UInt64(index))) & 0xFF))
        }
    }
}
