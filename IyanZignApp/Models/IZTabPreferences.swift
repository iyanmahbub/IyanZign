//
//  IZTabPreferences.swift
//  IyanZign
//
//  Which destination the application opens on. The bar itself is fixed: iOS and
//  iPadOS present Discover, Home, Library, Certificates, and Settings in that
//  order on every device, so a screenshot, a support call, and a deep link all
//  describe the same five places. Only the launch destination is a preference.
//

import Foundation
import Observation

@MainActor
@Observable
final class IZTabPreferences {
    /// Every destination, in the order the bar and the macOS sidebar render it.
    static let order: [IZRoute] = IZRoute.tabs

    /// Destination selected after the app finishes launching.
    var launchRoute: IZRoute {
        didSet {
            guard launchRoute.isTab else { return }
            defaults.set(launchRoute.rawValue, forKey: Self.launchKey)
        }
    }

    private let defaults: UserDefaults

    private static let launchKey = "IZLaunchDestination"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.string(forKey: Self.launchKey).flatMap(IZRoute.init(rawValue:))
        self.launchRoute = stored?.isTab == true ? stored ?? .home : .home
    }

    /// Destinations the bar shows, in order. The list is never empty.
    var visibleRoutes: [IZRoute] {
        Self.order
    }

    /// Whether `route` appears in the bar.
    func isVisible(_ route: IZRoute) -> Bool {
        Self.order.contains(route)
    }
}
