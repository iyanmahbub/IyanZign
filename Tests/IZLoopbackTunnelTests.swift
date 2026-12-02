//
//  IZLoopbackTunnelTests.swift
//  IyanZignTests
//
//  Tunnel configuration, network settings, and packet decoding. The relay itself
//  is driven by the system, so the suite covers every part that can be checked
//  without opening a tunnel.
//

import Foundation
@testable import IyanZignCore
import NetworkExtension
import XCTest

final class IZLoopbackTunnelTests: XCTestCase {
    func testSettingsRouteOnlyTheServiceAddress() {
        let configuration = IZLoopbackTunnelConfiguration(
            tunnelAddress: "10.7.0.2",
            peerAddress: "10.7.0.1",
            subnetMask: "255.255.255.0",
            loopbackPort: 27_015,
            mtu: 1_280
        )
        let settings = IZTunnelSettingsFactory.settings(for: configuration)
        XCTAssertEqual(settings.tunnelRemoteAddress, "10.7.0.1", "the remote address must be the peer")
        XCTAssertEqual(settings.ipv4Settings?.addresses ?? [], ["10.7.0.2"], "the tunnel address must be applied")
        XCTAssertEqual(settings.ipv4Settings?.includedRoutes?.count, 1, "only the service address is routed")
        XCTAssertEqual(settings.mtu?.intValue, 1_280, "the MTU must be applied")
        XCTAssertEqual(settings.dnsSettings?.servers ?? [], ["10.7.0.2"], "the tunnel must answer for its domain")
    }

    func testConfigurationRoundTripsThroughProtocolConfiguration() {
        let original = IZLoopbackTunnelConfiguration(loopbackPort: 62_078, mtu: 1_300)
        let protocolConfiguration = NETunnelProviderProtocol()
        protocolConfiguration.providerConfiguration = original.providerFields
        let restored = IZLoopbackTunnelConfiguration(protocolConfiguration: protocolConfiguration)
        XCTAssertEqual(restored.tunnelAddress, original.tunnelAddress, "the address must survive")
        XCTAssertEqual(restored.loopbackPort, 62_078, "the port must survive")
        XCTAssertEqual(restored.mtu, 1_300, "the MTU must survive")
    }

    func testConfigurationFallsBackToDefaults() {
        let restored = IZLoopbackTunnelConfiguration(protocolConfiguration: nil)
        XCTAssertEqual(restored.tunnelAddress, "10.7.0.2", "a missing configuration must fall back")
        XCTAssertEqual(restored.loopbackPort, IZUsbmuxClient.multiplexerPort, "the default port must be the mux daemon")
    }

    func testInternetChecksumMatchesKnownHeader() {
        var header = IZBinaryWriter()
        header.append(UInt8(0x45))
        header.append(UInt8(0))
        header.append(UInt16(0x0073))
        header.append(UInt16(0))
        header.append(UInt16(0x4000))
        header.append(UInt8(0x40))
        header.append(UInt8(0x11))
        header.append(UInt16(0))
        header.append(UInt32(0xC0A8_0001))
        header.append(UInt32(0xC0A8_00C7))
        let checksum = IZPacketChecksum.checksum(overTop: header.data, length: header.count)
        XCTAssertEqual(checksum, 0xB861, "the reference header must produce its published checksum")
    }

    func testPacketParsingRejectsMalformedHeaders() {
        XCTAssertNil(Packet(Data([0x60, 0, 0, 0])), "an IPv6 header is not accepted")
        XCTAssertNil(Packet(Data(repeating: 0x45, count: 12)), "a truncated header is not accepted")
        var header = IZBinaryWriter()
        header.append(UInt8(0x45))
        header.append(UInt8(0))
        header.append(UInt16(40))
        header.append(UInt16(0))
        header.append(UInt16(0))
        header.append(UInt8(64))
        header.append(UInt8(6))
        header.append(UInt16(0))
        header.append(UInt32(0x0A07_0002))
        header.append(UInt32(0x0A07_0001))
        var transport = IZBinaryWriter()
        transport.append(UInt16(49_152))
        transport.append(UInt16(27_015))
        transport.append(UInt32(1))
        transport.append(UInt32(0))
        transport.append(UInt8(0x50))
        transport.append(UInt8(0x02))
        transport.append(UInt16(65_535))
        transport.append(UInt16(0))
        transport.append(UInt16(0))
        let packet = try? unwrap(Packet(header.data + transport.data), "the fixture must parse")
        XCTAssertEqual(packet?.sourceAddress ?? 0, 0x0A07_0002, "the source address must be decoded")
        XCTAssertEqual(packet?.protocolNumber ?? 0, 6, "the protocol must be decoded")
        let transportHeader = try? unwrap(TransportHeader(packet?.payload ?? Data()), "the transport header must parse")
        XCTAssertEqual(transportHeader?.destinationPort ?? 0, 27_015, "the destination port must be decoded")
        XCTAssertTrue(transportHeader?.isSet(0x02) ?? false, "the SYN flag must be detected")
    }
}
