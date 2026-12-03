//
//  IZCertificateAuthority.swift
//  IyanZignCore
//
//  Key and certificate-signing-request generation. Apple issues a development
//  certificate in response to a PKCS #10 request; the private key stays in the
//  keychain and is never exported by the app.
//

import Foundation
import Security

/// Private key generated for a certificate request.
public struct IZSigningKey: @unchecked Sendable {
    /// Stable keychain tag used to find the key again.
    public let tag: String
    /// Private key reference.
    public let privateKey: SecKey

    public init(tag: String, privateKey: SecKey) {
        self.tag = tag
        self.privateKey = privateKey
    }

    /// PKCS #1 RSA public key bytes.
    public func publicKeyDER() throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw IZError.signing("the private key has no public half")
        }
        var failure: Unmanaged<CFError>?
        guard let data = SecKeyCopyExternalRepresentation(publicKey, &failure) as Data? else {
            let reason = failure?.takeRetainedValue().localizedDescription ?? "unknown"
            throw IZError.signing("the public key could not be exported: \(reason)")
        }
        return data
    }
}

/// Generates and retrieves keychain private keys.
public enum IZSigningKeyFactory {
    /// Create a new RSA key, replacing an abandoned key with the same tag.
    public static func create(tag: String) throws -> IZSigningKey {
        let tagData = Data(tag.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tagData,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA
        ]
        SecItemDelete(query as CFDictionary)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: tagData,
            kSecAttrLabel as String: tag,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        var failure: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &failure) else {
            let reason = failure?.takeRetainedValue().localizedDescription ?? "unknown"
            throw IZError.signing("the private key could not be created: \(reason)")
        }
        return IZSigningKey(tag: tag, privateKey: key)
    }

    /// Find an existing key by tag.
    public static func load(tag: String) throws -> IZSigningKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(tag.utf8),
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw IZError.notFound("the private key for \(tag) is not in the keychain")
        }
        let key = unsafeDowncast(item as AnyObject, to: SecKey.self)
        return IZSigningKey(tag: tag, privateKey: key)
    }

    /// Remove a key that is no longer used by a certificate.
    public static func remove(tag: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(tag.utf8)
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Builds the DER request sent to the certificate service.
public enum IZCertificateSigningRequest {
    /// Create a PKCS #10 request for `commonName`.
    public static func make(commonName: String, key: IZSigningKey) throws -> Data {
        let publicKey = try key.publicKeyDER()
        let subject = IZDER.sequence([
            IZDER.set([
                IZDER.sequence([
                    try IZDER.objectIdentifier("2.5.4.3"),
                    IZDER.utf8String(commonName)
                ])
            ])
        ])
        let algorithm = IZDER.sequence([
            try IZDER.objectIdentifier("1.2.840.113549.1.1.1"),
            IZDER.null()
        ])
        let subjectPublicKey = IZDER.sequence([
            algorithm,
            IZDER.bitString(publicKey)
        ])
        let requestInfo = IZDER.sequence([
            IZDER.integer(0),
            subject,
            subjectPublicKey,
            IZDER.encode(tag: 0xA0, content: Data())
        ])
        let signatureAlgorithm = IZDER.sequence([
            try IZDER.objectIdentifier("1.2.840.113549.1.1.11"),
            IZDER.null()
        ])
        var failure: Unmanaged<CFError>?
        guard SecKeyIsAlgorithmSupported(key.privateKey, .sign, .rsaSignatureMessagePKCS1v15SHA256) else {
            throw IZError.signing("the private key cannot sign a certificate request")
        }
        guard let signature = SecKeyCreateSignature(
            key.privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            requestInfo as CFData,
            &failure
        ) as Data? else {
            let reason = failure?.takeRetainedValue().localizedDescription ?? "unknown"
            throw IZError.signing("the certificate request could not be signed: \(reason)")
        }
        return IZDER.sequence([
            requestInfo,
            signatureAlgorithm,
            IZDER.bitString(signature)
        ])
    }
}
