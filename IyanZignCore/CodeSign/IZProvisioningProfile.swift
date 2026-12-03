//
//  IZProvisioningProfile.swift
//  IyanZignCore
//
//  A provisioning profile is a CMS signed-data structure whose payload is a
//  property list. The signer must confirm that the profile covers the bundle
//  identifier it is about to sign, that it is still valid, that the device is
//  listed, and that the signing certificate is one of the certificates embedded
//  in the profile.
//

import Foundation

/// Parsed provisioning profile facts.
public struct IZProvisioningProfile: Sendable, Equatable {
    /// Profile display name.
    public let name: String
    /// Profile identifier.
    public let uuid: String
    /// Team the profile belongs to.
    public let teamIdentifier: String
    /// Fully qualified application identifier, team prefix included.
    public let applicationIdentifier: String
    /// Bundle identifier without the team prefix.
    public let bundleIdentifier: String
    /// Expiry date.
    public let expirationDate: Date?
    /// Device identifiers the profile authorizes; empty when it is unrestricted.
    public let provisionedDevices: [String]
    /// Certificates embedded in the profile, in DER form.
    public let certificates: [Data]
    /// Entitlements payload, exactly as the profile carries it.
    public let entitlementsPlist: Data
    /// Whether the profile grants debugging rights.
    public let allowsDebugging: Bool

    /// Whether the profile authorizes `bundleIdentifier`.
    public func covers(bundleIdentifier candidate: String) -> Bool {
        guard !bundleIdentifier.isEmpty else { return false }
        if candidate == bundleIdentifier { return true }
        if bundleIdentifier.hasSuffix("*") {
            let prefix = String(bundleIdentifier.dropLast())
            return candidate.hasPrefix(prefix)
        }
        return false
    }

    /// Whether the profile is still inside its validity window.
    public func isValid(at date: Date = Date()) -> Bool {
        guard let expirationDate else { return false }
        return date < expirationDate
    }

    /// Whole days left before expiry, negative once expired.
    public var daysRemaining: Int? {
        guard let expirationDate else {
            return nil
        }
        return Calendar.current.dateComponents([.day], from: Date(), to: expirationDate).day
    }

    /// Whether the profile expires within a week.
    public var expiresSoon: Bool {
        guard let daysRemaining else {
            return false
        }
        return daysRemaining >= 0 && daysRemaining <= 7
    }

    /// Whether the profile lists `udid`, or authorizes every device.
    public func includes(device udid: String) -> Bool {
        provisionedDevices.isEmpty || provisionedDevices.contains(udid)
    }

    /// Whether the profile embeds `certificateDER`.
    public func includes(certificate certificateDER: Data) -> Bool {
        certificates.contains { IZDigest.equals($0, certificateDER) }
    }

    /// Parse a `.mobileprovision` payload.
    public init(data: Data) throws {
        let plist = try IZProvisioningProfile.embeddedPropertyList(in: data)
        guard let fields = try PropertyListSerialization.propertyList(from: plist, format: nil)
            as? [String: Any] else {
            throw IZError.invalidInput("provisioning profile is not a dictionary")
        }
        let entitlements = fields["Entitlements"] as? [String: Any] ?? [:]
        let applicationIdentifier = entitlements["application-identifier"] as? String ?? ""
        let teams = fields["TeamIdentifier"] as? [String] ?? []
        self.name = fields["Name"] as? String ?? ""
        self.uuid = fields["UUID"] as? String ?? ""
        self.teamIdentifier = teams.first ?? ""
        self.applicationIdentifier = applicationIdentifier
        if let separator = applicationIdentifier.firstIndex(of: ".") {
            self.bundleIdentifier = String(applicationIdentifier[applicationIdentifier.index(after: separator)...])
        } else {
            self.bundleIdentifier = applicationIdentifier
        }
        if let moment = fields["ExpirationDate"] as? Date {
            self.expirationDate = moment
        } else if let text = fields["ExpirationDate"] as? String {
            self.expirationDate = IZProvisioningProfile.parse(date: text)
        } else {
            self.expirationDate = nil
        }
        self.provisionedDevices = fields["ProvisionedDevices"] as? [String] ?? []
        self.certificates = fields["DeveloperCertificates"] as? [Data] ?? []
        self.allowsDebugging = entitlements["get-task-allow"] as? Bool ?? false
        guard let encoded = try? PropertyListSerialization.data(
            fromPropertyList: entitlements,
            format: .xml,
            options: 0
        ) else {
            throw IZError.invalidInput("provisioning profile entitlements could not be encoded")
        }
        self.entitlementsPlist = encoded
    }

    // MARK: - Private

    /// Walk the CMS wrapper and return the encapsulated property list.
    private static func embeddedPropertyList(in data: Data) throws -> Data {
        if data.starts(with: Data("<?xml".utf8)) || data.starts(with: Data("<plist".utf8)) {
            return data
        }
        let contentInfo = try IZDER.parseSingle(data)
        let fields = try contentInfo.children()
        guard fields.count >= 2 else {
            throw IZError.invalidInput("provisioning profile is not a CMS structure")
        }
        let explicit = try fields[1].children()
        guard let signedData = explicit.first else {
            throw IZError.invalidInput("provisioning profile has no signed data")
        }
        let parts = try signedData.children()
        guard parts.count >= 3 else {
            throw IZError.invalidInput("provisioning profile signed data is truncated")
        }
        let encapsulated = try parts[2].children()
        guard encapsulated.count >= 2 else {
            throw IZError.invalidInput("provisioning profile has no content")
        }
        let wrapper = try encapsulated[1].children()
        guard let payload = wrapper.first else {
            throw IZError.invalidInput("provisioning profile content is empty")
        }
        return payload.content
    }

    private static func parse(date text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
