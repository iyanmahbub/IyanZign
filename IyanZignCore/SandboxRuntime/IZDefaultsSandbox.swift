//
//  IZDefaultsSandbox.swift
//  IyanZignCore
//
//  Preferences isolation for virtual installations. Each installation reads and
//  writes its own suite, so signing in to a second account never overwrites the
//  state of the first.
//

import Foundation

/// Preferences isolation for one virtual installation.
public enum IZDefaultsSandbox {
    /// Suite name used by `app`.
    public static func suiteName(for app: IZVirtualApp) -> String {
        "com.iyanzign.virtual.defaults.\(app.id.uuidString.lowercased())"
    }

    /// Copy every value of `domain` into `app`'s suite.
    ///
    /// Values already present in the destination are left untouched, so a second
    /// invocation never overwrites a change the user made after the first import.
    @discardableResult
    public static func migrate(
        domain: String,
        to app: IZVirtualApp,
        defaults: UserDefaults? = nil
    ) -> Int {
        guard let source = defaults ?? UserDefaults(suiteName: domain) else {
            return 0
        }
        let destination = UserDefaults(suiteName: suiteName(for: app)) ?? .standard
        var copied = 0
        for (key, value) in source.dictionaryRepresentation() {
            guard !isSystemKey(key), destination.object(forKey: key) == nil else { continue }
            destination.set(value, forKey: key)
            copied += 1
        }
        return copied
    }

    /// Every key the suite currently holds.
    public static func contents(of app: IZVirtualApp) -> [String: Any] {
        UserDefaults(suiteName: suiteName(for: app))?.dictionaryRepresentation() ?? [:]
    }

    /// Remove the suite of an installation.
    public static func purge(_ app: IZVirtualApp) {
        let name = suiteName(for: app)
        UserDefaults.standard.removePersistentDomain(forName: name)
    }

    /// Keys that belong to the framework rather than to the application.
    private static func isSystemKey(_ key: String) -> Bool {
        key.hasPrefix("NS") || key.hasPrefix("Apple") || key.hasPrefix("WebKit")
    }
}
