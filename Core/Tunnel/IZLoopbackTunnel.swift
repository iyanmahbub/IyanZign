//
//  IZLoopbackTunnel.swift
//  IyanZignCore
//
//  Loopback packet tunnel. Applications that can only reach a fixed host address
//  need a local route to the daemon that owns the device link. The tunnel claims a
//  private address range, routes one service address into the provider, and the
//  provider relays those flows to the loopback port.
//

import Foundation
@preconcurrency import NetworkExtension

/// Tunnel addressing and relay configuration.
public struct IZLoopbackTunnelConfiguration: Sendable, Equatable {
    /// Address the tunnel presents to the system.
    public var tunnelAddress: String
    /// Peer address the tunnel accepts traffic for.
    public var peerAddress: String
    /// Subnet mask of the tunnel network.
    public var subnetMask: String
    /// Port the relay dials on the loopback interface.
    public var loopbackPort: UInt16
    /// Domain name the tunnel publishes.
    public var domainName: String
    /// Largest packet the tunnel forwards.
    public var mtu: Int

    public init(
        tunnelAddress: String = "10.7.0.2",
        peerAddress: String = "10.7.0.1",
        subnetMask: String = "255.255.255.0",
        loopbackPort: UInt16 = 27_015,
        domainName: String = "iyanzign.local",
        mtu: Int = 1400
    ) {
        self.tunnelAddress = tunnelAddress
        self.peerAddress = peerAddress
        self.subnetMask = subnetMask
        self.loopbackPort = loopbackPort
        self.domainName = domainName
        self.mtu = mtu
    }

    /// Keys the provider reads from its protocol configuration.
    public var providerFields: [String: String] {
        [
            "tunnelAddress": tunnelAddress,
            "peerAddress": peerAddress,
            "loopbackPort": String(loopbackPort),
            "mtu": String(mtu)
        ]
    }

    /// Restore a configuration from a protocol configuration, falling back to defaults.
    public init(protocolConfiguration: NETunnelProviderProtocol?) {
        let fields = protocolConfiguration?.providerConfiguration as? [String: String] ?? [:]
        self.init(
            tunnelAddress: fields["tunnelAddress"] ?? "10.7.0.2",
            peerAddress: fields["peerAddress"] ?? "10.7.0.1",
            loopbackPort: UInt16(fields["loopbackPort"] ?? "27015") ?? 27_015,
            mtu: Int(fields["mtu"] ?? "1400") ?? 1400
        )
    }
}

/// Builds the network settings the provider applies.
public enum IZTunnelSettingsFactory {
    /// Settings for `configuration`.
    public static func settings(for configuration: IZLoopbackTunnelConfiguration) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: configuration.peerAddress)
        let ipv4 = NEIPv4Settings(
            addresses: [configuration.tunnelAddress],
            subnetMasks: [configuration.subnetMask]
        )
        ipv4.includedRoutes = [
            NEIPv4Route(destinationAddress: configuration.peerAddress, subnetMask: configuration.subnetMask)
        ]
        ipv4.excludedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = ipv4
        settings.mtu = NSNumber(value: configuration.mtu)
        let dns = NEDNSSettings(servers: [configuration.tunnelAddress])
        dns.matchDomains = [configuration.domainName]
        settings.dnsSettings = dns
        return settings
    }
}

/// Installs and controls the loopback tunnel.
public actor IZLoopbackTunnel {
    private let configuration: IZLoopbackTunnelConfiguration
    private let providerBundleIdentifier: String
    private var manager: NETunnelProviderManager?

    /// Create a controller for the tunnel that ships as `providerBundleIdentifier`.
    public init(
        configuration: IZLoopbackTunnelConfiguration = IZLoopbackTunnelConfiguration(),
        providerBundleIdentifier: String = "com.iyanzign.app.tunnel"
    ) {
        self.configuration = configuration
        self.providerBundleIdentifier = providerBundleIdentifier
    }

    /// Current tunnel status.
    public func status() async -> NEVPNStatus {
        guard let manager = try? await preparedManager() else {
            return .invalid
        }
        return manager.connection.status
    }

    /// Start the tunnel, installing its configuration when necessary.
    public func start() async throws {
        let manager = try await preparedManager()
        do {
            try manager.connection.startVPNTunnel()
        } catch {
            throw IZError.transport("tunnel could not start: \(error.localizedDescription)")
        }
    }

    /// Stop the tunnel.
    public func stop() async {
        manager?.connection.stopVPNTunnel()
    }

    /// Remove the installed configuration.
    public func uninstall() async throws {
        guard let manager = try? await preparedManager() else { return }
        manager.connection.stopVPNTunnel()
        do {
            try await manager.removeFromPreferences()
        } catch {
            throw IZError.transport("tunnel configuration could not be removed")
        }
        self.manager = nil
    }

    // MARK: - Private

    private func preparedManager() async throws -> NETunnelProviderManager {
        if let manager {
            return manager
        }
        let existing = try await NETunnelProviderManager.loadAllFromPreferences()
        let manager = existing.first ?? NETunnelProviderManager()
        let protocolConfiguration = NETunnelProviderProtocol()
        protocolConfiguration.providerBundleIdentifier = providerBundleIdentifier
        protocolConfiguration.serverAddress = configuration.peerAddress
        protocolConfiguration.providerConfiguration = configuration.providerFields
        manager.protocolConfiguration = protocolConfiguration
        manager.localizedDescription = "IyanZign tunnel"
        manager.isEnabled = true
        do {
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
        } catch {
            throw IZError.transport("tunnel configuration could not be saved: \(error.localizedDescription)")
        }
        self.manager = manager
        return manager
    }
}
