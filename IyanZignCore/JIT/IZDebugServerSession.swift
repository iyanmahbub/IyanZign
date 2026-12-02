//
//  IZDebugServerSession.swift
//  IyanZignCore
//
//  Remote debug protocol client. The debug server speaks a framed text protocol:
//  a command starts with `$`, ends with `#` and a two-digit checksum, and the peer
//  acknowledges with `+` or `-`. Attaching a process grants it the debugged
//  entitlement, which is what allows just-in-time compilation without a tunnel to
//  a desktop debugger.
//

import Foundation

/// Attaches the remote debug server to an application.
public struct IZDebugServerSession: IZDebugServerAttaching {
    /// Service the debug proxy listens on.
    public static let serviceName = "com.apple.internal.dt.remote.debugproxy"

    /// Opens a socket to the debug proxy for one target.
    public typealias Connector = @Sendable (IZJITTarget) async throws -> IZSocket

    private let connector: Connector

    public init(connector: @escaping Connector) {
        self.connector = connector
    }

    public func attach(to target: IZJITTarget) async throws -> Int {
        let socket = try await connector(target)
        defer { socket.close() }
        let protocolSession = IZRemoteDebugProtocol(socket: socket)
        try await protocolSession.handshake()
        let identifier = try await resolveProcess(target, session: protocolSession)
        let reply = try await protocolSession.send("vAttach;\(String(identifier, radix: 16))")
        if reply.hasPrefix("E") {
            throw IZError.runtime("the debug server refused to attach: \(reply)")
        }
        IZDiagnostics.log("debug server attached to process \(identifier)", category: .jit)
        return identifier
    }

    public func detach(processIdentifier: Int) async {
        IZDiagnostics.log("debug session released for process \(processIdentifier)", category: .jit)
    }

    // MARK: - Private

    private func resolveProcess(
        _ target: IZJITTarget,
        session: IZRemoteDebugProtocol
    ) async throws -> Int {
        if let identifier = target.processIdentifier, identifier > 0 {
            return identifier
        }
        let listing = try await session.send("qProcessInfo")
        let details = IZRemoteDebugProtocol.keyValues(in: listing)
        if let text = details["pid"], let identifier = Int(text, radix: 16) ?? Int(text) {
            return identifier
        }
        throw IZError.runtime("the debug server reported no process for \(target.bundleIdentifier)")
    }
}

/// Framed remote debug protocol over a byte stream.
public struct IZRemoteDebugProtocol {
    private let socket: IZSocket

    public init(socket: IZSocket) {
        self.socket = socket
    }

    /// Enter no-acknowledgement mode, which makes every reply a single frame.
    public func handshake() async throws {
        let reply = try await send("QStartNoAckMode", expectAcknowledgement: true)
        guard reply.hasPrefix("OK") || reply.isEmpty else {
            throw IZError.protocolViolation("the debug server refused no-acknowledgement mode")
        }
    }

    /// Send one command and return its reply text.
    public func send(_ command: String, expectAcknowledgement: Bool = true) async throws -> String {
        let frame = IZRemoteDebugProtocol.frame(command)
        try await socket.send(frame)
        if expectAcknowledgement {
            let acknowledgement = try await socket.receive(exactly: 1)
            if acknowledgement == Data([0x2D]) {
                throw IZError.runtime("the debug server rejected the command \(command)")
            }
        }
        return try await readReply()
    }

    /// Parse `key:value;` pairs used by the process and thread listings.
    public static func keyValues(in reply: String) -> [String: String] {
        var values: [String: String] = [:]
        for field in reply.split(separator: ";") {
            let parts = field.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[String(parts[0])] = String(parts[1])
        }
        return values
    }

    /// Frame a command with its modulo-256 checksum.
    public static func frame(_ command: String) -> Data {
        var checksum: UInt8 = 0
        for byte in command.utf8 {
            checksum = checksum &+ byte
        }
        let suffix = String(format: "%02x", checksum)
        return Data("$\(command)#\(suffix)".utf8)
    }

    // MARK: - Private

    private func readReply() async throws -> String {
        var payload = Data()
        while true {
            let byte = try await socket.receive(exactly: 1)
            guard let value = byte.first else {
                throw IZError.protocolViolation("the debug server closed the frame")
            }
            if value == 0x24 {
                payload.removeAll()
                continue
            }
            if value == 0x23 {
                _ = try await socket.receive(exactly: 2)
                guard let text = String(data: payload, encoding: .utf8) else {
                    throw IZError.protocolViolation("the debug server sent a non-text frame")
                }
                return text
            }
            payload.append(value)
        }
    }
}
