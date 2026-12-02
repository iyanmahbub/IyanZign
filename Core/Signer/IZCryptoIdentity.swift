//
//  IZCryptoIdentity.swift
//  IyanZignCore
//
//  A signing identity loaded from a PKCS #12 archive. The identity carries the
//  leaf certificate, the intermediate chain used by the CMS signature, and the
//  team identifier that must also appear in the code directory and the profile.
//

import Foundation
import Security

/// Certificate and key used to sign a package.
public struct IZCryptoIdentity: @unchecked Sendable {
    /// Keychain identity backing the signature.
    public let identity: SecIdentity
    /// Leaf certificate.
    public let leaf: SecCertificate
    /// Intermediate certificates, leaf first.
    public let chain: [SecCertificate]
    /// Facts read from the leaf certificate.
    public let facts: IZX509Certificate
    /// Team identifier the certificate belongs to.
    public let teamIdentifier: String?

    /// Import an identity from a PKCS #12 archive.
    public init(p12: Data, password: String) throws {
        guard !p12.isEmpty else {
            throw IZError.invalidInput("signing archive is empty")
        }
        var items: CFArray?
        let options: [String: Any] = [kSecImportExportPassphrase as String: password]
        let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess else {
            throw IZError.authentication("the signing archive could not be opened (status \(status))")
        }
        guard let entries = items as? [[String: Any]], let first = entries.first,
              let rawIdentity = first[kSecImportItemIdentity as String],
              CFGetTypeID(rawIdentity as CFTypeRef) == SecIdentityGetTypeID() else {
            throw IZError.authentication("the signing archive holds no identity")
        }
        // The type identifier above proves the value is an identity.
        let identity = unsafeDowncast(rawIdentity as AnyObject, to: SecIdentity.self)
        var certificate: SecCertificate?
        let copyStatus = SecIdentityCopyCertificate(identity, &certificate)
        guard copyStatus == errSecSuccess, let certificate else {
            throw IZError.authentication("the signing archive holds no certificate")
        }
        let chain = (first[kSecImportItemCertChain as String] as? [SecCertificate]) ?? [certificate]
        let facts = try IZX509Certificate(certificate: certificate)
        self.identity = identity
        self.leaf = certificate
        self.chain = chain
        self.facts = facts
        self.teamIdentifier = facts.organizationalUnit
    }

    /// Whether the certificate is inside its validity window.
    public func isValid(at date: Date = Date()) -> Bool {
        facts.isValid(at: date)
    }

    /// Extract the private key used by `SecKeyCreateSignature`.
    public func privateKey() throws -> SecKey {
        var key: SecKey?
        let status = SecIdentityCopyPrivateKey(identity, &key)
        guard status == errSecSuccess, let key else {
            throw IZError.signing("the signing identity has no private key")
        }
        return key
    }

    /// DER representation of the leaf certificate.
    public func leafDER() -> Data {
        SecCertificateCopyData(leaf) as Data
    }

    /// DER representations of the chain, leaf first, intermediates after.
    public func chainDER() -> [Data] {
        chain.map { SecCertificateCopyData($0) as Data }
    }

    /// Certificate bytes used by the CMS certificate set.
    public func certificatesForSignature() -> [Data] {
        let leafBytes = leafDER()
        let intermediates = chainDER().filter { !IZDigest.equals($0, leafBytes) }
        return [leafBytes] + intermediates
    }
}
