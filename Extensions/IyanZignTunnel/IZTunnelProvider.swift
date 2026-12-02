//
//  IZTunnelProvider.swift
//  IyanZignTunnel
//
//  Principal class of the packet tunnel extension. The engine implements the
//  tunnel; this target exists so the system has an extension bundle whose
//  entitlement and Info.plist declare the packet tunnel provider point.
//

import IyanZignCore
import NetworkExtension

/// Packet tunnel entry point loaded by the system.
///
/// `NSExtensionPrincipalClass` names this type, and the application starts it
/// through `NETunnelProviderManager` with the identifier
/// `com.iyanzign.app.tunnel`.
final class IZTunnelProvider: IZLoopbackTunnelProvider, @unchecked Sendable {}
