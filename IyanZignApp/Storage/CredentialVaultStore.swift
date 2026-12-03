//
//  IZCredentialVault.swift
//  IyanZign
//
//  Where signing material lives. The archive, its password, and the profile are
//  sealed into one keychain item, so the interface can offer a pass card and a
//  re-sign without ever writing a `.p12` to disk. The item is readable after the
//  first unlock and never syncs to another device.
//

import Foundation
import IyanZignCore
import Security

/// Keychain-backed store for signing credentials.
enum IZCredentialVault {
    /// Keychain service the item belongs to.
    static let service = "com.iyanzign.credentials"
    /// Account name inside the service.
    static let account = "signing"

    /// Save `credentials`, replacing whatever was stored before.
    static func store(_ credentials: IZStoredCredentials) throws {
        let payload = try JSONEncoder().encode(credentials)
        try remove()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: payload
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw IZError.io("the credential vault refused the item (status \(status))")
        }
    }

    /// Read the stored credentials, when there are any.
    static func load() -> IZStoredCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(IZStoredCredentials.self, from: data)
    }

    /// Delete the stored item, if there is one.
    static func remove() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw IZError.io("the credential vault refused the deletion (status \(status))")
        }
    }

    /// Reconstruct the signing identity, whether imported as an archive or
    /// issued for a keychain private key.
    static func identity(from stored: IZStoredCredentials) throws -> IZCryptoIdentity {
        if let certificate = stored.issuedCertificate, let tag = stored.issuedPrivateKeyTag {
            return try IZCryptoIdentity(
                certificate: certificate,
                chain: stored.issuedCertificateChain,
                privateKeyTag: tag
            )
        }
        return try IZCryptoIdentity(
            p12: stored.certificateArchive,
            password: stored.certificatePassword
        )
    }

    /// Flatten the stored identity into the facts the pass card shows.
    static func describe(stored: IZStoredCredentials, now: Date = Date()) throws -> IZSigningCertificate {
        let identity = try identity(from: stored)
        let facts = identity.facts
        let remaining = facts.notAfter.map { Int($0.timeIntervalSince(now) / 86_400) }
        return IZSigningCertificate(
            id: facts.serialNumber,
            commonName: facts.commonName,
            teamIdentifier: identity.teamIdentifier,
            serialNumber: facts.serialNumber,
            notBefore: facts.notBefore,
            notAfter: facts.notAfter,
            isExpired: !facts.isValid(at: now),
            daysRemaining: remaining
        )
    }

    /// Flatten an archive and password into the facts the pass card shows.
    static func describe(archive: Data, password: String, now: Date = Date()) throws -> IZSigningCertificate {
        let identity = try IZCryptoIdentity(p12: archive, password: password)
        let facts = identity.facts
        let remaining = facts.notAfter.map { Int($0.timeIntervalSince(now) / 86_400) }
        return IZSigningCertificate(
            id: facts.serialNumber,
            commonName: facts.commonName,
            teamIdentifier: identity.teamIdentifier,
            serialNumber: facts.serialNumber,
            notBefore: facts.notBefore,
            notAfter: facts.notAfter,
            isExpired: !facts.isValid(at: now),
            daysRemaining: remaining
        )
    }

    /// Flatten a profile into the facts the pass card shows.
    static func describe(profile data: Data, now: Date = Date()) throws -> IZProvisioningSummary {
        let profile = try IZProvisioningProfile(data: data)
        let remaining = profile.expirationDate.map { Int($0.timeIntervalSince(now) / 86_400) }
        return IZProvisioningSummary(
            id: profile.uuid,
            name: profile.name,
            teamIdentifier: profile.teamIdentifier,
            applicationIdentifier: profile.applicationIdentifier,
            bundleIdentifier: profile.bundleIdentifier,
            expirationDate: profile.expirationDate,
            deviceCount: profile.provisionedDevices.count,
            allowsDebugging: profile.allowsDebugging,
            isExpired: !profile.isValid(at: now),
            daysRemaining: remaining
        )
    }
}
