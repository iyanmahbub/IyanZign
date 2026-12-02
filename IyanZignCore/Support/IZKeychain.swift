//
//  IZKeychain.swift
//  IyanZignCore
//
//  Keychain bridge for host identities. A pairing record carries a host
//  certificate and its private key; lockdown sessions and package staging need
//  them as a `SecIdentity`, which only exists once both items live in a
//  keychain. Nothing here is persisted by the engine itself.
//

import Foundation
import Security

/// Keychain operations required to materialize a host identity.
public enum IZKeychain {
    /// Import a certificate and its private key, then return the identity.
    public static func importIdentity(
        certificate certificateData: Data,
        privateKey: Data,
        label: String
    ) throws -> IZTLSIdentity {
        let normalizedKey = try normalize(privateKey: privateKey)
        try addAuxiliaryCertificate(certificateData, label: "\(label).certificate")
        try addPrivateKey(normalizedKey, tag: label)
        guard let securityIdentity = findIdentity(tag: label) else {
            throw IZError.runtime("no identity could be created for \(label)")
        }
        return IZTLSIdentity(identity: securityIdentity)
    }

    /// Remove every item the engine imported under `label`.
    public static func remove(tag: String) {
        let tagData = Data(tag.utf8)
        let keyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tagData
        ]
        let certificateQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: "\(tag).certificate"
        ]
        SecItemDelete(keyQuery as CFDictionary)
        SecItemDelete(certificateQuery as CFDictionary)
    }

    // MARK: - Private

    private static func addAuxiliaryCertificate(_ certificateData: Data, label: String) throws {
        guard let certificate = SecCertificateCreateWithData(nil, certificateData as CFData) else {
            throw IZError.invalidInput("host certificate is not a DER X.509 certificate")
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
            kSecAttrLabel as String: label
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw IZError.runtime("certificate import failed with status \(status)")
        }
    }

    private static func addPrivateKey(_ data: Data, tag: String) throws {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
        ]
        var failure: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(data as CFData, attributes as CFDictionary, &failure) else {
            throw IZError.invalidInput("host private key could not be decoded")
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(tag.utf8),
            kSecValueRef as String: key,
            kSecAttrIsPermanent as String: true
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw IZError.runtime("private key import failed with status \(status)")
        }
    }

    private static func findIdentity(tag: String) -> SecIdentity? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecAttrApplicationTag as String: Data(tag.utf8)
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let result,
              CFGetTypeID(result) == SecIdentityGetTypeID() else {
            return nil
        }
        // The type identifier above proves the value is an identity.
        return unsafeDowncast(result as AnyObject, to: SecIdentity.self)
    }

    /// Pairing records carry PEM or raw PKCS #1 data; normalize to DER.
    private static func normalize(privateKey: Data) throws -> Data {
        guard let text = String(data: privateKey, encoding: .utf8),
              text.contains("-----BEGIN") else {
            return privateKey
        }
        let body = text
            .split(separator: "\n")
            .filter { !$0.hasPrefix("-----") }
            .joined()
        guard let decoded = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else {
            throw IZError.invalidInput("PEM private key is not valid base64")
        }
        return try wrapPKCS1InPKCS8IfNeeded(decoded)
    }

    /// A `SecKeyCreateWithData` RSA import accepts PKCS #1 directly; the record
    /// usually carries PKCS #1, so the data is returned unchanged.
    private static func wrapPKCS1InPKCS8IfNeeded(_ der: Data) throws -> Data {
        guard !der.isEmpty else {
            throw IZError.invalidInput("private key is empty")
        }
        return der
    }
}
