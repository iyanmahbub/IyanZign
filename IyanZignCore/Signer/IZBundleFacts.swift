//
//  IZBundleFacts.swift
//  IyanZignCore
//
//  Facts read from an application bundle's property list. The signer needs the
//  identifier for the code directory, the executable name for the Mach-O pass,
//  and the version so the caller can report what was signed.
//

import Foundation

/// Application bundle facts.
public struct IZBundleFacts: Sendable, Equatable {
    /// Bundle identifier.
    public let bundleIdentifier: String
    /// Executable file name inside the bundle.
    public let executable: String
    /// User-visible name.
    public let displayName: String
    /// Marketing version.
    public let version: String
    /// Build number.
    public let buildNumber: String
    /// Minimum operating system the bundle declares.
    public let minimumOSVersion: String
    /// URL schemes the bundle registers.
    public let urlSchemes: [String]
    /// File extensions the bundle opens, including types and exported names.
    public let documentTypes: [String]
    /// Raw property list.
    public let plist: Data

    /// Read the facts from a bundle directory.
    public init(bundle: URL) throws {
        let plistURL = bundle.appendingPathComponent("Info.plist")
        let data: Data
        do {
            data = try Data(contentsOf: plistURL)
        } catch {
            throw IZError.io("bundle at \(bundle.lastPathComponent) has no readable Info.plist")
        }
        guard let fields = try PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any] else {
            throw IZError.signing("Info.plist is not a dictionary")
        }
        let identifier = fields["CFBundleIdentifier"] as? String ?? ""
        guard !identifier.isEmpty else {
            throw IZError.signing("Info.plist declares no CFBundleIdentifier")
        }
        let executable = fields["CFBundleExecutable"] as? String ?? ""
        guard !executable.isEmpty else {
            throw IZError.signing("Info.plist declares no CFBundleExecutable")
        }
        let schemes = (fields["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        let types = (fields["CFBundleDocumentTypes"] as? [[String: Any]] ?? [])
            .flatMap { entry in
                (entry["CFBundleTypeExtensions"] as? [String] ?? [])
                    + (entry["LSItemContentTypes"] as? [String] ?? [])
            }
        self.bundleIdentifier = identifier
        self.executable = executable
        self.displayName = fields["CFBundleDisplayName"] as? String
            ?? fields["CFBundleName"] as? String
            ?? executable
        self.version = fields["CFBundleShortVersionString"] as? String ?? "0.0.0"
        self.buildNumber = fields["CFBundleVersion"] as? String ?? "0"
        self.minimumOSVersion = fields["MinimumOSVersion"] as? String ?? ""
        self.urlSchemes = schemes
        self.documentTypes = types
        self.plist = data
    }
}
