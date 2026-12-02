//
//  IZLoopbackTunnelProvider.swift
//  IyanZignCore
//
//  Network extension entry point for the loopback tunnel. The provider applies
//  the tunnel settings, reads packets from the system, hands them to the relay,
//  and writes the segments the relay produces back into the tunnel.
//

import Darwin
import Foundation
@preconcurrency import NetworkExtension

/// Packet tunnel that publishes a loopback service to the device.
public final class IZLoopbackTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    // The provider is driven by the system on its own queue; the relay is the
    // only shared state and it guards every field with a lock.
    private var relay: IZLoopbackRelay?

    override public func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let configuration = IZLoopbackTunnelConfiguration(
            protocolConfiguration: protocolConfiguration as? NETunnelProviderProtocol
        )
        let settings = IZTunnelSettingsFactory.settings(for: configuration)
        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else {
                completionHandler(error)
                return
            }
            if let error {
                completionHandler(error)
                return
            }
            let relay = IZLoopbackRelay(configuration: configuration) { [weak self] packets in
                self?.write(packets)
            }
            self.relay = relay
            self.pump()
            completionHandler(nil)
        }
    }

    override public func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        relay?.closeAll()
        relay = nil
        completionHandler()
    }

    // MARK: - Private

    private func pump() {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.relay?.handle(packets)
            self.pump()
        }
    }

    private func write(_ packets: [Data]) {
        guard !packets.isEmpty else { return }
        let protocols = packets.map { _ in NSNumber(value: AF_INET) }
        packetFlow.writePackets(packets, withProtocols: protocols)
    }
}
