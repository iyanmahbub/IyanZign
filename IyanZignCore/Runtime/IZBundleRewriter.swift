//
//  IZBundleRewriter.swift
//  IyanZignCore
//
//  Bundle identity rewriting for the virtual runtime. Each virtual installation
//  receives its own identifier, its own display name, and its own URL schemes so
//  the system treats two copies of one application as two distinct applications.
//

import Foundation

/// Rewrites the identity of an application bundle.
public enum IZBundleRewriter {
    /// Prefix applied to every URL scheme a virtual installation registers.
    public static let schemePrefix = "iyanzign-virtual-"

    /// Rewrite the property list of `bundle` in place.
    public static func rewrite(bundle: URL, bundleIdentifier: String, displayName: String) throws {
        let plistURL = bundle.appendingPathComponent("Info.plist")
        let data: Data
        do {
            data = try Data(contentsOf: plistURL)
        } catch {
            throw IZError.io("bundle has no readable Info.plist")
        }
        let rewritten = try rewrite(
            plist: data,
            bundleIdentifier: bundleIdentifier,
            displayName: displayName
        )
        do {
            try rewritten.write(to: plistURL, options: .atomic)
        } catch {
            throw IZError.io("rewritten Info.plist could not be written")
        }
    }

    /// Rewrite a property list buffer and return the new buffer.
    public static func rewrite(
        plist data: Data,
        bundleIdentifier: String,
        displayName: String
    ) throws -> Data {
        guard var fields = try PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any] else {
            throw IZError.runtime("Info.plist is not a dictionary")
        }
        guard !bundleIdentifier.isEmpty else {
            throw IZError.invalidInput("virtual bundle identifier is empty")
        }
        fields["CFBundleIdentifier"] = bundleIdentifier
        fields["CFBundleDisplayName"] = displayName
        fields["CFBundleName"] = displayName
        if let types = fields["CFBundleURLTypes"] as? [[String: Any]] {
            fields["CFBundleURLTypes"] = types.map { entry -> [String: Any] in
                var updated = entry
                let schemes = entry["CFBundleURLSchemes"] as? [String] ?? []
                updated["CFBundleURLSchemes"] = schemes.map { scheme in
                    scheme.hasPrefix(schemePrefix) ? scheme : schemePrefix + scheme
                }
                return updated
            }
        }
        guard let encoded = try? PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        ) else {
            throw IZError.runtime("rewritten Info.plist could not be encoded")
        }
        return encoded
    }

    /// Bundle identifier a virtual installation presents.
    public static func virtualIdentifier(source: String, copy: Int, prefix: String) -> String {
        IZVirtualRuntime.virtualIdentifier(for: source, copy: copy, prefix: prefix)
    }
}
