//
//  IZTabPreferences.swift
//  IyanZign
//
//  Which destinations the tab bar shows, and in what order. Five destinations are
//  available and the user chooses; the bar always keeps at least two, because a
//  tab view with one tab has no way to express a selection.
//

import Foundation
import Observation

@MainActor
@Observable
final class IZTabPreferences {
    /// Every destination in the order the bar renders them.
    private(set) var order: [IZRoute]
    /// Destinations the user hid.
    private(set) var hidden: Set<IZRoute>

    private let defaults: UserDefaults

    private static let orderKey = "IZTabOrder"
    private static let hiddenKey = "IZTabHidden"
    /// Fewest tabs the bar can show.
    static let minimumVisible = 2

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedOrder = defaults.stringArray(forKey: Self.orderKey) ?? []
        let restored = storedOrder.compactMap(IZRoute.init(rawValue:)).filter(\.isTab)
        let missing = IZRoute.tabs.filter { !restored.contains($0) }
        self.order = restored + missing
        self.hidden = Set(
            (defaults.stringArray(forKey: Self.hiddenKey) ?? [])
                .compactMap(IZRoute.init(rawValue:))
                .filter(\.isTab)
        )
        // A stored list that hides everything is a corrupt list, not a choice.
        if visibleRoutes.count < Self.minimumVisible {
            self.hidden = []
        }
    }

    /// Destinations the bar shows, in order.
    var visibleRoutes: [IZRoute] {
        order.filter { !hidden.contains($0) }
    }

    /// Whether every destination is visible.
    var showsEverything: Bool {
        hidden.isEmpty
    }

    /// Whether the bar shows `route`.
    func isVisible(_ route: IZRoute) -> Bool {
        !hidden.contains(route)
    }

    /// Whether hiding `route` would leave too few tabs.
    func canHide(_ route: IZRoute) -> Bool {
        hidden.contains(route) || visibleRoutes.count > Self.minimumVisible
    }

    /// Show or hide `route`.
    func setVisible(_ visible: Bool, for route: IZRoute) {
        guard route.isTab else { return }
        if visible {
            hidden.remove(route)
        } else if canHide(route) {
            hidden.insert(route)
        }
        persist()
    }

    /// Move destinations inside the list of every destination.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    /// Restore the default order and show every destination.
    func reset() {
        order = IZRoute.tabs
        hidden = []
        persist()
    }

    // MARK: - Private

    private func persist() {
        defaults.set(order.map(\.rawValue), forKey: Self.orderKey)
        defaults.set(hidden.map(\.rawValue).sorted(), forKey: Self.hiddenKey)
    }
}
