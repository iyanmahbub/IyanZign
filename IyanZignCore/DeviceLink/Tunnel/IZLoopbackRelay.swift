//
//  IZLoopbackRelay.swift
//  IyanZignCore
//
//  Packet relay behind the loopback tunnel. The relay terminates the transport
//  handshake of each flow that enters the tunnel, forwards its payload to the
//  loopback service, and writes the answer back as segments addressed to the
//  application that opened the flow. It carries one stream per flow without
//  retransmission, which is sufficient for the request and response protocol the
//  local daemon speaks and keeps the relay free of a user-space IP stack.
//

import Darwin
import Foundation
import Network

/// Relays tunnel flows to a loopback service.
public final class IZLoopbackRelay: @unchecked Sendable {
    /// Flow identifier: source and destination of the transport conversation.
    private struct FlowKey: Hashable {
        let sourceAddress: UInt32
        let sourcePort: UInt16
        let destinationAddress: UInt32
        let destinationPort: UInt16
    }

    /// One relayed conversation.
    private final class Flow: @unchecked Sendable {
        let key: FlowKey
        let connection: NWConnection
        var nextSequence: UInt32
        var expectedSequence: UInt32
        var isClosing = false

        init(key: FlowKey, connection: NWConnection, initialSequence: UInt32, expected: UInt32) {
            self.key = key
            self.connection = connection
            self.nextSequence = initialSequence &+ 1
            self.expectedSequence = expected
        }
    }

    private static let synFlag: UInt8 = 0x02
    private static let ackFlag: UInt8 = 0x10
    private static let pshFlag: UInt8 = 0x08
    private static let finFlag: UInt8 = 0x01
    private static let rstFlag: UInt8 = 0x04

    private let configuration: IZLoopbackTunnelConfiguration
    private let emit: @Sendable ([Data]) -> Void
    private let queue = DispatchQueue(label: "com.iyanzign.core.tunnel")
    private let lock = NSLock()
    private var flows: [FlowKey: Flow] = [:]
    private var sequenceCounter: UInt32 = 0x1000

    /// Create a relay that publishes outbound packets through `emit`.
    public init(configuration: IZLoopbackTunnelConfiguration, emit: @escaping @Sendable ([Data]) -> Void) {
        self.configuration = configuration
        self.emit = emit
    }

    /// Handle packets read from the tunnel.
    public func handle(_ packets: [Data]) {
        var outbound: [Data] = []
        for packet in packets {
            guard let parsed = Packet(packet) else { continue }
            switch parsed.protocolNumber {
            case 6:
                outbound.append(contentsOf: handleTransport(parsed))
            default:
                continue
            }
        }
        if !outbound.isEmpty {
            emit(outbound)
        }
    }

    /// Close every relayed flow.
    public func closeAll() {
        lock.lock()
        let active = Array(flows.values)
        flows.removeAll()
        lock.unlock()
        for flow in active {
            flow.connection.cancel()
        }
    }

    // MARK: - Transport

    private func handleTransport(_ packet: Packet) -> [Data] {
        guard let transport = TransportHeader(packet.payload) else { return [] }
        let key = FlowKey(
            sourceAddress: packet.sourceAddress,
            sourcePort: transport.sourcePort,
            destinationAddress: packet.destinationAddress,
            destinationPort: transport.destinationPort
        )
        if transport.isSet(Self.rstFlag) {
            closeFlow(key)
            return []
        }
        if transport.isSet(Self.synFlag) {
            return openFlow(key: key, packet: packet, transport: transport)
        }
        lock.lock()
        let flow = flows[key]
        lock.unlock()
        guard let flow else {
            return [segment(for: packet, transport: transport, flags: Self.rstFlag | Self.ackFlag, payload: Data())]
        }
        if transport.isSet(Self.finFlag) {
            closeFlow(key)
            return [segment(for: packet, transport: transport, flags: Self.finFlag | Self.ackFlag, payload: Data())]
        }
        if !transport.payload.isEmpty {
            flow.connection.send(content: transport.payload, completion: .contentProcessed { _ in })
            lock.lock()
            flow.expectedSequence = transport.sequence &+ UInt32(transport.payload.count)
            lock.unlock()
        }
        return [segment(for: packet, transport: transport, flags: Self.ackFlag, payload: Data())]
    }

    private func openFlow(key: FlowKey, packet: Packet, transport: TransportHeader) -> [Data] {
        lock.lock()
        let alreadyOpen = flows[key] != nil
        let initial = sequenceCounter
        sequenceCounter = sequenceCounter &+ 0x1000
        lock.unlock()
        if alreadyOpen {
            return []
        }
        guard let port = NWEndpoint.Port(rawValue: configuration.loopbackPort) else {
            return []
        }
        let connection = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: port, using: .tcp)
        let flow = Flow(
            key: key,
            connection: connection,
            initialSequence: initial,
            expected: transport.sequence &+ 1
        )
        lock.lock()
        flows[key] = flow
        lock.unlock()
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .failed = state {
                self.closeFlow(key)
            }
        }
        connection.start(queue: queue)
        receive(on: flow)
        let answer = segment(
            for: packet,
            transport: transport,
            flags: Self.synFlag | Self.ackFlag,
            payload: Data(),
            sequenceOverride: initial,
            acknowledgmentOverride: transport.sequence &+ 1
        )
        return [answer]
    }

    private func receive(on flow: Flow) {
        let limit = 16_384
        flow.connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, done, error in
            guard let self else { return }
            var outbound: [Data] = []
            if let data, !data.isEmpty {
                lock.lock()
                let sequence = flow.nextSequence
                let acknowledgment = flow.expectedSequence
                flow.nextSequence = sequence &+ UInt32(data.count)
                lock.unlock()
                outbound.append(
                    self.segment(
                        key: flow.key,
                        sequence: sequence,
                        acknowledgment: acknowledgment,
                        flags: Self.pshFlag | Self.ackFlag,
                        payload: data
                    )
                )
            }
            if done || error != nil {
                self.closeFlow(flow.key)
            }
            if !outbound.isEmpty {
                self.emit(outbound)
            }
            if !done, error == nil {
                self.receive(on: flow)
            }
        }
    }

    private func closeFlow(_ key: FlowKey) {
        lock.lock()
        let flow = flows.removeValue(forKey: key)
        lock.unlock()
        flow?.connection.cancel()
    }

    // MARK: - Segment construction

    private func segment(
        for packet: Packet,
        transport: TransportHeader,
        flags: UInt8,
        payload: Data,
        sequenceOverride: UInt32? = nil,
        acknowledgmentOverride: UInt32? = nil
    ) -> Data {
        segment(
            key: FlowKey(
                sourceAddress: packet.sourceAddress,
                sourcePort: transport.sourcePort,
                destinationAddress: packet.destinationAddress,
                destinationPort: transport.destinationPort
            ),
            sequence: sequenceOverride ?? transport.sequence,
            acknowledgment: acknowledgmentOverride ?? (transport.sequence &+ 1),
            flags: flags,
            payload: payload
        )
    }

    private func segment(
        key: FlowKey,
        sequence: UInt32,
        acknowledgment: UInt32,
        flags: UInt8,
        payload: Data
    ) -> Data {
        var transport = IZBinaryWriter()
        transport.append(key.destinationPort)
        transport.append(key.sourcePort)
        transport.append(sequence)
        transport.append(acknowledgment)
        transport.append(UInt8(5 << 4))
        transport.append(flags)
        transport.append(UInt16(65_535))
        transport.append(UInt16(0))
        transport.append(UInt16(0))
        transport.append(payload)

        var header = IZBinaryWriter()
        header.append(UInt8(0x45))
        header.append(UInt8(0))
        header.append(UInt16(20 + transport.count))
        header.append(UInt16(0))
        header.append(UInt16(0x4000))
        header.append(UInt8(64))
        header.append(UInt8(6))
        header.append(UInt16(0))
        header.append(key.destinationAddress)
        header.append(key.sourceAddress)
        var packet = header.data
        packet.append(transport.data)
        let transportChecksum = IZPacketChecksum.checksum(
            over: packet,
            offset: 20,
            pseudoHeader: IZPacketChecksum.pseudoHeader(
                source: key.destinationAddress,
                destination: key.sourceAddress,
                protocolNumber: 6,
                length: transport.count
            )
        )
        let transportOffset = 20 + 16
        packet.replaceSubrange(transportOffset..<(transportOffset + 2), with: bytes(of: transportChecksum))
        let headerChecksum = IZPacketChecksum.checksum(overTop: packet, length: 20)
        packet.replaceSubrange(10..<12, with: bytes(of: headerChecksum))
        return packet
    }

    private func bytes(of value: UInt16) -> Data {
        Data([UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }
}

/// Internet checksum used by the IP and TCP headers.
public enum IZPacketChecksum {
    /// Checksum over a pseudo header followed by `length` bytes of `packet`.
    public static func checksum(over packet: Data, offset: Int, pseudoHeader: Data) -> UInt16 {
        var sum = accumulate(pseudoHeader)
        let end = min(packet.count, offset + (packet.count - offset))
        sum = add(sum, accumulate(packet.subdata(in: offset..<end)))
        return finish(sum)
    }

    /// Checksum over the leading `length` bytes of `packet`.
    public static func checksum(overTop packet: Data, length: Int) -> UInt16 {
        finish(accumulate(packet.prefix(length)))
    }

    /// Pseudo header for a transport checksum.
    public static func pseudoHeader(
        source: UInt32,
        destination: UInt32,
        protocolNumber: UInt8,
        length: Int
    ) -> Data {
        var writer = IZBinaryWriter()
        writer.append(source)
        writer.append(destination)
        writer.append(UInt8(0))
        writer.append(protocolNumber)
        writer.append(UInt16(length))
        return writer.data
    }

    private static func accumulate(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        var index = 0
        let bytes = [UInt8](data)
        while index + 1 < bytes.count {
            sum = add(sum, UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1]))
            index += 2
        }
        if index < bytes.count {
            sum = add(sum, UInt32(bytes[index]) << 8)
        }
        return sum
    }

    private static func add(_ sum: UInt32, _ value: UInt32) -> UInt32 {
        var total = sum &+ value
        while total >> 16 != 0 {
            total = (total & 0xFFFF) &+ (total >> 16)
        }
        return total
    }

    private static func finish(_ sum: UInt32) -> UInt16 {
        UInt16(~sum & 0xFFFF)
    }
}

/// Parsed IPv4 header and payload.
struct Packet {
    let sourceAddress: UInt32
    let destinationAddress: UInt32
    let protocolNumber: UInt8
    let payload: Data

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 20, bytes[0] >> 4 == 4 else { return nil }
        let headerLength = Int(bytes[0] & 0x0F) * 4
        guard headerLength >= 20, bytes.count >= headerLength else { return nil }
        sourceAddress = Packet.address(bytes, at: 12)
        destinationAddress = Packet.address(bytes, at: 16)
        protocolNumber = bytes[9]
        let totalLength = Int(bytes[2]) << 8 | Int(bytes[3])
        let end = totalLength > 0 ? min(totalLength, bytes.count) : bytes.count
        payload = Data(bytes[headerLength..<end])
    }

    private static func address(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }
}

/// Parsed transport header.
struct TransportHeader {
    let sourcePort: UInt16
    let destinationPort: UInt16
    let sequence: UInt32
    let acknowledgment: UInt32
    let flags: UInt8
    let payload: Data

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 20 else { return nil }
        sourcePort = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        destinationPort = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        sequence = (UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16 | UInt32(bytes[6]) << 8 | UInt32(bytes[7]))
        acknowledgment = (UInt32(bytes[8]) << 24 | UInt32(bytes[9]) << 16 | UInt32(bytes[10]) << 8 | UInt32(bytes[11]))
        flags = bytes[13]
        let headerLength = Int(bytes[12] >> 4) * 4
        guard headerLength >= 20, bytes.count >= headerLength else { return nil }
        payload = Data(bytes[headerLength...])
    }

    /// Whether `flag` is set.
    func isSet(_ flag: UInt8) -> Bool {
        flags & flag != 0
    }
}
