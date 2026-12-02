//
//  IZDeepLink.swift
//  IyanZign
//
//  The single parser for the `iyanzign://` scheme. No view reads a URL directly;
//  every destination is derived here so the routing table stays in one place.
//

import Foundation
import IyanZignCore

/// Destination a link or a tab selects.
public enum IZRoute: String, Sendable, Hashable, CaseIterable {
    case library
    case device
    case backup
    case settings

    /// Title shown in the tab bar and the sidebar.
    public var title: String {
        switch self {
        case .library: return "Library"
        case .device: return "Device"
        case .backup: return "Backup"
        case .settings: return "Settings"
        }
    }

    /// Symbol shown next to the title.
    public var symbolName: String {
        switch self {
        case .library: return "square.stack.3d.up"
        case .device: return "cable.connector"
        case .backup: return "lock.doc"
        case .settings: return "gearshape"
        }
    }
}

/// Parsed form of an inbound link.
public struct IZDeepLink: Sendable, Equatable {
    /// Scheme the application answers to.
    public static let scheme = "iyanzign"

    /// Destination the link selects.
    public let route: IZRoute
    /// Bundle identifier carried by the link, when one is present.
    public let bundleIdentifier: String?

    /// Parse a link, returning `nil` when it belongs to another application.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let host = (url.host ?? "").lowercased()
        switch host {
        case "library", "apps":
            route = .library
        case "device", "tunnel", "jit":
            route = .device
        case "backup", "izbackup":
            route = .backup
        case "settings":
            route = .settings
        default:
            route = .library
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        bundleIdentifier = components?.queryItems?.first(where: { $0.name == "bundle" })?.value
    }

    /// Route for a file the system hands to the application.
    public static func route(forFileAt url: URL) -> IZRoute? {
        url.pathExtension.lowercased() == IZBackupManager.fileExtension ? .backup : nil
    }
}
