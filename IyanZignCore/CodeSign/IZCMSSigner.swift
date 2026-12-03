//
//  IZCMSSigner.swift
//  IyanZignCore
//
//  Detached CMS SignedData builder. The code directory superblob carries the
//  signature as a CMS `ContentInfo` with no encapsulated content: the signed
//  attributes hold the digest of the blobs preceding the signature, and the
//  signature itself is produced by the platform with PKCS #1 v1.5.
//

import Foundation
import Security

/// CMS detached signature construction.
public enum IZCMSSigner {
    /// Content type of plain data.
    public static let dataObjectIdentifier = "1.2.840.113549.1.7.1"
    /// Content type of a signed-data structure.
    public static let signedDataObjectIdentifier = "1.2.840.113549.1.7.2"
    /// RSA encryption algorithm.
    public static let rsaObjectIdentifier = "1.2.840.113549.1.1.1"
    /// Content type attribute.
    public static let contentTypeAttribute = "1.2.840.113549.1.9.3"
    /// Message digest attribute.
    public static let messageDigestAttribute = "1.2.840.113549.1.9.4"
    /// Signing time attribute.
    public static let signingTimeAttribute = "1.2.840.113549.1.9.5"

    /// Produce a detached CMS signature over `content`.
    public static func detachedSignature(
        content: Data,
        identity: IZCryptoIdentity,
        algorithm: IZDigest.Algorithm = .sha256,
        signingTime: Date = Date()
    ) throws -> Data {
        let digest = IZDigest.hash(content, algorithm: algorithm)
        let attributes = try signedAttributes(digest: digest, signingTime: signingTime)
        let attributeSet = IZDER.set(attributes)
        let key = try identity.privateKey()
        let signature = try sign(attributeSet, key: key, algorithm: algorithm)

        let digestAlgorithm = try algorithmIdentifier(algorithm)
        let signedAttributesField = IZDER.encode(
            tag: 0xA0,
            content: IZDER.concatenate(attributes)
        )
        let issuerAndSerial = IZDER.sequence([
            identity.facts.issuerEncoded,
            IZDER.encode(tag: 0x02, content: identity.facts.serialContent)
        ])
        let signerInfo = IZDER.sequence([
            IZDER.integer(1),
            issuerAndSerial,
            digestAlgorithm,
            signedAttributesField,
            IZDER.sequence([try IZDER.objectIdentifier(rsaObjectIdentifier), IZDER.null()]),
            IZDER.octetString(signature)
        ])
        let certificates = IZDER.encode(
            tag: 0xA0,
            content: IZDER.concatenate(identity.certificatesForSignature())
        )
        let signedData = IZDER.sequence([
            IZDER.integer(1),
            IZDER.set([digestAlgorithm]),
            IZDER.sequence([try IZDER.objectIdentifier(dataObjectIdentifier)]),
            certificates,
            IZDER.set([signerInfo])
        ])
        return IZDER.sequence([
            try IZDER.objectIdentifier(signedDataObjectIdentifier),
            IZDER.explicitContext(number: 0, element: signedData)
        ])
    }

    // MARK: - Private

    private static func signedAttributes(digest: Data, signingTime: Date) throws -> [Data] {
        let contentType = IZDER.sequence([
            try IZDER.objectIdentifier(contentTypeAttribute),
            IZDER.set([try IZDER.objectIdentifier(dataObjectIdentifier)])
        ])
        let messageDigest = IZDER.sequence([
            try IZDER.objectIdentifier(messageDigestAttribute),
            IZDER.set([IZDER.octetString(digest)])
        ])
        let time = IZDER.sequence([
            try IZDER.objectIdentifier(signingTimeAttribute),
            IZDER.set([IZDER.generalizedTime(signingTime)])
        ])
        return [contentType, messageDigest, time]
    }

    private static func algorithmIdentifier(_ algorithm: IZDigest.Algorithm) throws -> Data {
        IZDER.sequence([
            try IZDER.objectIdentifier(algorithm.objectIdentifier),
            IZDER.null()
        ])
    }

    private static func sign(
        _ attributes: Data,
        key: SecKey,
        algorithm: IZDigest.Algorithm
    ) throws -> Data {
        let padding: SecKeyAlgorithm = algorithm == .sha384
            ? .rsaSignatureMessagePKCS1v15SHA384
            : .rsaSignatureMessagePKCS1v15SHA256
        guard SecKeyIsAlgorithmSupported(key, .sign, padding) else {
            throw IZError.signing("the private key cannot produce a \(algorithm.displayName) signature")
        }
        var failure: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            key,
            padding,
            attributes as CFData,
            &failure
        ) else {
            let reason = failure?.takeRetainedValue().localizedDescription ?? "unknown key error"
            throw IZError.signing("CMS signing failed: \(reason)")
        }
        return signature as Data
    }
}
