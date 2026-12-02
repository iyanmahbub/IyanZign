//
//  IZKeychainSandbox.swift
//  IyanZignCore
//
//  Keychain isolation for virtual installations. An item is only visible to the
//  access group it was written under, so giving each installation its own group
//  keeps credentials of two copies of the same application apart.
//

import Foundation
import Security

/// Computes the keychain configuration of a virtual installation.
public enum IZKeychainSandbox {
    /// Prefix every isolated access group starts with.
    public static let groupPrefix = "group.com.iyanzign.virtual"

    /// Access group of one installation.
    public static func accessGroup(for app: IZVirtualApp, suffix: String) -> String {
        "\(suffix).\(app.id.uuidString.lowercased())"
    }

    /// Access groups a bundle is allowed to reach, application group first.
    public static func accessGroups(for app: IZVirtualApp, suffix: String) -> [String] {
        [accessGroup(for: app, suffix: suffix), "\(groupPrefix).\(app.bundleIdentifier)"]
    }

    /// Rewrite an entitlements dictionary so the installation is isolated.
    public static func isolatedEntitlements(
        _ entitlements: [String: Any],
        app: IZVirtualApp,
        suffix: String
    ) -> [String: Any] {
        var updated = entitlements
        let existing = entitlements["keychain-access-groups"] as? [String] ?? []
        updated["keychain-access-groups"] = accessGroups(for: app, suffix: suffix) + existing
        updated["application-identifier"] = app.bundleIdentifier
        return updated
    }

    /// Add the isolation attributes to a keychain query.
    public static func query(base: [String: Any], app: IZVirtualApp, suffix: String) -> [String: Any] {
        var query = base
        query[kSecAttrAccessGroup as String] = accessGroup(for: app, suffix: suffix)
        return query
    }

    /// Every item written under `app`'s own access group.
    public static func items(for app: IZVirtualApp, suffix: String) -> [[String: Any]] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: accessGroup(for: app, suffix: suffix),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            return []
        }
        return items
    }

    /// Remove every credential written by an installation.
    public static func purge(app: IZVirtualApp, suffix: String) -> Int {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: accessGroup(for: app, suffix: suffix)
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess ? 1 : 0
    }
}
