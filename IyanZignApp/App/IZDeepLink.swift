//
//  IZDeepLink.swift
//  IyanZign
//
//  The single parser for the `iyanzign://` scheme. No view reads a URL directly;
//  every destination is derived here so the routing table stays in one place.
//  Files the system hands to the application are routed by the same table, which
//  is why `.izbackup`, `.ipa`, `.dylib`, and `.deb` share one entry point.
//

import Foundation
import IyanZignCore

/// Destination a link or a tab selects.
public enum IZRoute: String, Sendable, Hashable, CaseIterable, Identifiable {
    case home
    case discover
    case sources
    case library
    case certificates
    case device
    case backup
    case settings

    /// Destinations the user can place in the tab bar, in their default order.
    public static let tabs: [IZRoute] = [.home, .discover, .sources, .library, .certificates]

    /// Whether the tab bar may host this destination.
    public var isTab: Bool {
        Self.tabs.contains(self)
    }

    /// Identifier used by selection bindings and by the tab bar.
    public var id: String {
        rawValue
    }

    /// Title shown in the tab bar and the sidebar.
    public var title: String {
        switch self {
        case .home: return "Home"
        case .discover: return "Discover"
        case .sources: return "Sources"
        case .library: return "Library"
        case .certificates: return "Certificates"
        case .device: return "Device"
        case .backup: return "Backup"
        case .settings: return "Settings"
        }
    }

    /// Symbol shown next to the title.
    public var symbolName: String {
        switch self {
        case .home: return "house"
        case .discover: return "sparkle.magnifyingglass"
        case .sources: return "square.stack.3d.down.right"
        case .library: return "square.stack.3d.up"
        case .certificates: return "checkmark.seal"
        case .device: return "cable.connector"
        case .backup: return "lock.doc"
        case .settings: return "gearshape"
        }
    }
}

/// What a link or a document asks the application to do.
public enum IZDeepLinkAction: Sendable, Equatable {
    /// Show a destination.
    case show(IZRoute)
    /// Install or stage the package at `url`.
    case install(URL)
    /// Add the source feed at `url`.
    case addSource(URL)
    /// Import a signing archive and its optional provisioning profile.
    case importCertificate(p12: URL, provision: URL?, password: String?)
}

/// Parsed form of an inbound link or document.
public struct IZDeepLink: Sendable, Equatable {
    /// Scheme the application answers to.
    public static let scheme = "iyanzign"

    /// Destination the link selects.
    public let route: IZRoute
    /// Bundle identifier carried by the link, when one is present.
    public let bundleIdentifier: String?
    /// Package, feed, or signing archive the link points at.
    public let payloadURL: URL?
    /// Provisioning profile that accompanies a signing archive.
    public let secondaryPayloadURL: URL?
    /// Archive password supplied by a one-tap identity link.
    public let password: String?

    /// Parse a link, returning `nil` when it belongs to another application.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let host = (url.host() ?? "").lowercased()
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func queryValue(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        func queryURL(_ name: String) -> URL? {
            guard let raw = queryValue(name) else { return nil }
            return URL(string: raw)
        }
        let isCertificateLink = ["certificates", "cert", "identity", "signing"].contains(host)
        secondaryPayloadURL = isCertificateLink ? queryURL("prov") : nil
        password = isCertificateLink ? queryValue("pass") : nil
        switch host {
        case "install", "ipa":
            route = .library
            payloadURL = queryURL("url")
        case "source", "sources", "feed":
            route = .sources
            payloadURL = queryURL("url")
        case "device", "tunnel", "jit":
            route = .device
            payloadURL = nil
        case "certificates", "cert", "identity", "signing":
            route = .certificates
            payloadURL = queryURL("p12") ?? queryURL("url")
        case "backup", "izbackup":
            route = .backup
            payloadURL = nil
        case "settings":
            route = .settings
            payloadURL = nil
        case "home":
            route = .home
            payloadURL = nil
        case "discover":
            route = .discover
            payloadURL = queryURL("url")
        case "library", "apps", "signed":
            route = .library
            payloadURL = queryURL("url")
        default:
            route = .discover
            payloadURL = queryURL("url")
        }
        bundleIdentifier = queryValue("bundle")
    }

    /// What the link asks for, in the form the router acts on.
    public var action: IZDeepLinkAction {
        guard let payloadURL else { return .show(route) }
        if route == .certificates {
            return .importCertificate(
                p12: payloadURL,
                provision: secondaryPayloadURL,
                password: password
            )
        }
        return route == .sources ? .addSource(payloadURL) : .install(payloadURL)
    }

    /// Route for a file the system hands to the application.
    public static func route(forFileAt url: URL) -> IZRoute? {
        switch url.pathExtension.lowercased() {
        case IZBackupManager.fileExtension:
            return .backup
        case "ipa":
            return .library
        case "json":
            return .sources
        default:
            return nil
        }
    }
}
