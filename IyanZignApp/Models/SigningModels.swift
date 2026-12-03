//
//  SigningModels.swift
//  IyanZign
//
//  Signing facts, flattened for the interface. The engine keeps a `SecIdentity`
//  and a parsed profile; the screens need strings, dates, and a badge, so the
//  values are copied into these records and the key material never leaves the
//  vault.
//

import Foundation

/// Facts about the certificate that signs packages.
struct IZSigningCertificate: Sendable, Identifiable, Equatable {
    /// Stable identifier: the serial number, which is unique per issuer.
    let id: String
    /// Subject common name, usually the team name.
    let commonName: String
    /// Team identifier, when the certificate carries one.
    let teamIdentifier: String?
    /// Serial number as the certificate encodes it.
    let serialNumber: String
    /// Start of the validity window.
    let notBefore: Date?
    /// End of the validity window.
    let notAfter: Date?
    /// Whether the certificate has expired.
    let isExpired: Bool
    /// Whole days left before expiry, negative once expired.
    let daysRemaining: Int?

    /// Whether the certificate expires within a week.
    var expiresSoon: Bool {
        guard let daysRemaining else { return false }
        return daysRemaining >= 0 && daysRemaining <= 7
    }

    /// Short status the pass card shows.
    var statusLabel: String {
        if isExpired {
            return "Expired"
        }
        if expiresSoon {
            return "Expires soon"
        }
        return "Valid"
    }
}

/// Facts about the profile that authorizes a signature.
struct IZProvisioningSummary: Sendable, Identifiable, Equatable {
    /// Profile identifier, which is unique per profile.
    let id: String
    /// Display name the profile carries.
    let name: String
    /// Team the profile belongs to.
    let teamIdentifier: String
    /// Application identifier, wildcard included.
    let applicationIdentifier: String
    /// Bundle identifier the profile covers.
    let bundleIdentifier: String
    /// Expiry date.
    let expirationDate: Date?
    /// Number of devices the profile lists; zero means unrestricted.
    let deviceCount: Int
    /// Whether the profile grants debugging rights.
    let allowsDebugging: Bool
    /// Whether the profile has expired.
    let isExpired: Bool
    /// Whole days left before expiry, negative once expired.
    let daysRemaining: Int?

    /// Whether the profile expires within a week.
    var expiresSoon: Bool {
        guard let daysRemaining else { return false }
        return daysRemaining >= 0 && daysRemaining <= 7
    }

    /// Short status the pass card shows.
    var statusLabel: String {
        if isExpired {
            return "Expired"
        }
        if expiresSoon {
            return "Expires soon"
        }
        return "Valid"
    }

    /// Coverage shown under the bundle pattern.
    var coverageLabel: String {
        deviceCount == 0 ? "Every device" : "\(deviceCount) devices"
    }

    /// Whether the profile authorizes `bundleIdentifier`.
    func covers(bundleIdentifier candidate: String) -> Bool {
        guard !candidate.isEmpty else { return false }
        if candidate == bundleIdentifier { return true }
        guard bundleIdentifier.hasSuffix("*") else { return false }
        return candidate.hasPrefix(String(bundleIdentifier.dropLast()))
    }
}

/// Credentials as the vault stores them.
struct IZStoredCredentials: Codable, Sendable, Equatable {
    /// PKCS #12 archive holding the identity.
    var certificateArchive: Data
    /// Password that opens the archive.
    var certificatePassword: String
    /// Provisioning profile, when one has been imported.
    var provisioningProfile: Data?
    /// Leaf certificate issued through the developer portal.
    var issuedCertificate: Data? = nil
    /// Chain that accompanies an issued certificate.
    var issuedCertificateChain: [Data] = []
    /// Keychain tag of the private key that pairs with the issued certificate.
    var issuedPrivateKeyTag: String? = nil

    /// Whether any signing certificate is present.
    var hasCertificate: Bool {
        !certificateArchive.isEmpty || issuedCertificate != nil
    }
}
