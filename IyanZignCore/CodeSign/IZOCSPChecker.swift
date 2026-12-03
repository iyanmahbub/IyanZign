//
//  IZOCSPChecker.swift
//  IyanZignCore
//
//  Live revocation checking. Apple revokes a certificate when the account asks
//  for it, and a revoked certificate signs packages that the device rejects on
//  first launch. The checker builds an OCSP request for the leaf certificate,
//  asks Apple's responder, verifies the responder signature, and decodes the
//  single response that answers it.
//

import CryptoKit
import Foundation
import Security

/// What signing should do with a revocation result.
public enum IZRevocationPolicy: String, Codable, Sendable, CaseIterable, Identifiable {
    case warn
    case block
    case allow

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .warn: return "Warn"
        case .block: return "Block revoked"
        case .allow: return "Allow"
        }
    }
}

/// Result of one revocation check.
public struct IZOCSPStatus: Sendable, Equatable {
    /// Revocation state reported by the responder.
    public enum State: String, Sendable, CaseIterable {
        case good = "Valid"
        case revoked = "Revoked"
        case unknown = "Unknown"
        case unchecked = "Unchecked"
    }

    /// State reported by the responder.
    public let state: State
    /// Moment the check completed.
    public let checkedAt: Date
    /// Responder that answered.
    public let responder: String
    /// Whether the signed response verified against its embedded certificate.
    public let signatureVerified: Bool
    /// Revocation time supplied by the responder, when present.
    public let revocationDate: Date?
    /// Revocation reason supplied by the responder, when present.
    public let revocationReason: String?

    public init(
        state: State,
        checkedAt: Date,
        responder: String,
        signatureVerified: Bool = false,
        revocationDate: Date? = nil,
        revocationReason: String? = nil
    ) {
        self.state = state
        self.checkedAt = checkedAt
        self.responder = responder
        self.signatureVerified = signatureVerified
        self.revocationDate = revocationDate
        self.revocationReason = revocationReason
    }

    /// Whether signing may continue under `policy`.
    ///
    /// Only an observed revocation stops the job: an unchecked or unknown
    /// state means the responder could not answer, and blocking on that would
    /// stop signing whenever the network is unavailable.
    public func allowsSigning(policy: IZRevocationPolicy = .block) -> Bool {
        switch policy {
        case .allow, .warn:
            return true
        case .block:
            return state != .revoked
        }
    }

    /// Whether signing may continue under the default block policy.
    public var allowsSigning: Bool {
        allowsSigning(policy: .block)
    }
}

/// Revocation checking boundary, injectable for tests.
public protocol IZOcspChecking: Sendable {
    func check(identity: IZCryptoIdentity) async throws -> IZOCSPStatus
}

/// Live OCSP checker.
public struct IZLiveOcspChecker: IZOcspChecking {
    /// Apple's certificate status responder.
    public static let defaultResponder = URL(string: "https://ocsp.apple.com/ocsp03-wwdr2")

    /// Fallback used when a caller explicitly clears the responder.
    static let fallbackResponder =
        URL(string: "https://ocsp.apple.com") ?? URL(fileURLWithPath: "/")

    private let responder: URL
    private let transport: any IZHTTPTransport
    private let now: @Sendable () -> Date

    /// Create a checker that talks to `responder`.
    public init(
        responder: URL? = IZLiveOcspChecker.defaultResponder,
        transport: any IZHTTPTransport = IZURLSessionTransport(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.responder = responder ?? IZLiveOcspChecker.fallbackResponder
        self.transport = transport
        self.now = clock
    }

    public func check(identity: IZCryptoIdentity) async throws -> IZOCSPStatus {
        let request = try requestBody(for: identity)
        let response = try await transport.perform(
            IZHTTPRequest(
                url: responder,
                method: "POST",
                headers: ["Content-Type": "application/ocsp-request", "Connection": "close"],
                body: request,
                timeout: 20
            )
        )
        guard response.isSuccess else {
            throw IZError.transport("certificate status responder answered HTTP \(response.status)")
        }
        let decoded = try IZLiveOcspChecker.decode(responseBody: response.body)
        return IZOCSPStatus(
            state: decoded.state,
            checkedAt: now(),
            responder: responder.host ?? "unknown",
            signatureVerified: decoded.signatureVerified,
            revocationDate: decoded.revocationDate,
            revocationReason: decoded.revocationReason
        )
    }

    // MARK: - Request

    private func requestBody(for identity: IZCryptoIdentity) throws -> Data {
        var issuerFacts: IZX509Certificate?
        for candidate in identity.chain {
            guard let facts = try? IZX509Certificate(certificate: candidate) else { continue }
            if IZDigest.equals(facts.subjectEncoded, identity.facts.issuerEncoded) {
                issuerFacts = facts
                break
            }
        }
        guard let issuerFacts else {
            throw IZError.signing("the intermediate certificate that issued the leaf is missing")
        }
        let sha1 = "1.3.14.3.2.26"
        let issuerNameHash = Data(Insecure.SHA1.hash(data: identity.facts.issuerEncoded))
        let issuerKeyHash = Data(Insecure.SHA1.hash(data: issuerFacts.publicKeyBits))
        let certificateIdentifier = IZDER.sequence([
            IZDER.sequence([try IZDER.objectIdentifier(sha1), IZDER.null()]),
            IZDER.octetString(issuerNameHash),
            IZDER.octetString(issuerKeyHash),
            IZDER.encode(tag: 0x02, content: identity.facts.serialContent)
        ])
        return IZDER.sequence([
            IZDER.sequence([
                IZDER.sequence([certificateIdentifier])
            ])
        ])
    }

    // MARK: - Response

    private struct Decoded: Sendable {
        let state: IZOCSPStatus.State
        let signatureVerified: Bool
        let revocationDate: Date?
        let revocationReason: String?
    }

    private static func decode(responseBody: Data) throws -> Decoded {
        let root = try IZDER.parseSingle(responseBody)
        let fields = try root.children()
        guard let statusField = fields.first else {
            throw IZError.protocolViolation("empty certificate status response")
        }
        let status = try statusField.integerValue()
        guard status == 0 else {
            throw IZError.transport("certificate status responder returned status \(status)")
        }
        guard fields.count >= 2 else {
            throw IZError.protocolViolation("certificate status response carries no payload")
        }
        let decoded = try unwrap(fields: fields)
        let entry = decoded.entry
        let signatureVerified = decoded.signatureVerified
        switch entry[1].tagNumber {
        case 0:
            return Decoded(
                state: .good,
                signatureVerified: signatureVerified,
                revocationDate: nil,
                revocationReason: nil
            )
        case 1:
            let details = try revocationDetails(entry[1])
            return Decoded(
                state: .revoked,
                signatureVerified: signatureVerified,
                revocationDate: details.date,
                revocationReason: details.reason
            )
        case 2:
            return Decoded(
                state: .unknown,
                signatureVerified: signatureVerified,
                revocationDate: nil,
                revocationReason: nil
            )
        default:
            return Decoded(
                state: .unknown,
                signatureVerified: signatureVerified,
                revocationDate: nil,
                revocationReason: nil
            )
        }
    }

    /// Peel the explicit envelope down to the signature, the entry, and the signer.
    ///
    /// Each nesting level is a separate ASN.1 wrapper, so every hop is validated
    /// before the next is read rather than trusting the length of the chain.
    private struct Unwrapped {
        let basicFields: [IZDERNode]
        let entry: [IZDERNode]
        let signatureVerified: Bool
    }

    private static func unwrap(
        fields: [IZDERNode]
    ) throws -> Unwrapped {
        guard fields.count >= 2 else {
            throw IZError.protocolViolation("certificate status response carries no payload")
        }
        let responseBytes = try fields[1].children()
        guard let explicit = responseBytes.first else {
            throw IZError.protocolViolation("certificate status response is truncated")
        }
        let wrapper = try explicit.children()
        guard wrapper.count >= 2, wrapper[0].tagNumber == 0x04 else {
            throw IZError.protocolViolation("certificate status payload is malformed")
        }
        let basic = try IZDER.parseSingle(wrapper[1].content)
        let basicFields = try basic.children()
        guard let responseData = basicFields.first else {
            throw IZError.protocolViolation("basic certificate status response is empty")
        }
        let signatureVerified = try verifySignature(basicFields: basicFields)
        let parts = try responseData.children()
        guard let responses = parts.first(where: { $0.tag == IZDER.Universal.sequence }) else {
            throw IZError.protocolViolation("certificate status response lists nothing")
        }
        let singles = try IZDER.parse(responses.content)
        guard let single = singles.first else {
            throw IZError.protocolViolation("certificate status response has no entry")
        }
        let entry = try single.children()
        guard entry.count >= 2 else {
            throw IZError.protocolViolation("certificate status entry is truncated")
        }
        return Unwrapped(
            basicFields: basicFields,
            entry: entry,
            signatureVerified: signatureVerified
        )
    }

    private static func revocationDetails(_ node: IZDERNode) throws -> (date: Date?, reason: String?) {
        let children = try node.children()
        guard let time = children.first else {
            return (nil, nil)
        }
        var reason: String?
        if children.count > 1 {
            let explicit = try children[1].children()
            if let code = try explicit.first?.enumeratedReason() {
                reason = reasonLabel(code)
            }
        }
        return (IZDER.generalizedTime(from: time.content), reason)
    }

    private static func reasonLabel(_ code: Int) -> String {
        switch code {
        case 0: return "Unspecified"
        case 1: return "Key compromise"
        case 2: return "CA compromise"
        case 3: return "Affiliation changed"
        case 4: return "Superseded"
        case 5: return "Cessation of operation"
        case 6: return "Certificate hold"
        case 8: return "Remove from CRL"
        case 9: return "Privilege withdrawn"
        case 10: return "AA compromise"
        default: return "Reason \(code)"
        }
    }

    private static func verifySignature(basicFields: [IZDERNode]) throws -> Bool {
        guard basicFields.count >= 3 else {
            return false
        }
        let responseData = basicFields[0]
        let signature = basicFields[2]
        guard let certificateField = basicFields.first(where: { $0.tag == 0xA0 }) else {
            throw IZError.protocolViolation("certificate status response has no responder certificate")
        }
        let certificateNodes = try IZDER.parse(certificateField.content)
        guard let certificateNode = certificateNodes.first,
              let certificate = SecCertificateCreateWithData(nil, certificateNode.serialized as CFData),
              let key = SecCertificateCopyKey(certificate) else {
            throw IZError.protocolViolation("responder certificate could not be read")
        }
        let algorithm = try signatureAlgorithm(basicFields[1])
        guard SecKeyIsAlgorithmSupported(key, .verify, algorithm) else {
            throw IZError.protocolViolation("responder certificate uses an unsupported signature")
        }
        let signatureBytes = signature.content.dropFirst()
        var failure: Unmanaged<CFError>?
        let verified = SecKeyVerifySignature(
            key,
            algorithm,
            responseData.serialized as CFData,
            Data(signatureBytes) as CFData,
            &failure
        )
        if !verified {
            let reason = failure?.takeRetainedValue().localizedDescription ?? "signature mismatch"
            throw IZError.authentication("certificate status response signature is invalid: \(reason)")
        }
        return true
    }

    private static func signatureAlgorithm(_ node: IZDERNode) throws -> SecKeyAlgorithm {
        let children = try node.children()
        guard let identifier = children.first else {
            throw IZError.protocolViolation("responder signature algorithm is missing")
        }
        switch try identifier.objectIdentifierValue() {
        case "1.2.840.113549.1.1.11":
            return .rsaSignatureMessagePKCS1v15SHA256
        case "1.2.840.113549.1.1.12":
            return .rsaSignatureMessagePKCS1v15SHA384
        case "1.2.840.113549.1.1.13":
            return .rsaSignatureMessagePKCS1v15SHA512
        case "1.2.840.113549.1.1.5":
            return .rsaSignatureMessagePKCS1v15SHA1
        default:
            throw IZError.protocolViolation("responder signature algorithm is unsupported")
        }
    }
}

private extension IZDERNode {
    func enumeratedReason() throws -> Int? {
        guard tag == 0xA0 || tag == 0x0A else {
            return nil
        }
        let value = try IZDER.parseSingle(content)
        return try Int(value.integerValue())
    }

    func objectIdentifierValue() throws -> String {
        guard tag == 0x06 else {
            throw IZError.protocolViolation("expected an object identifier")
        }
        var components: [Int] = []
        var value = 0
        for (index, byte) in content.enumerated() {
            value = value << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                if index == 0 {
                    components.append(value / 40)
                    components.append(value % 40)
                } else {
                    components.append(value)
                }
                value = 0
            }
        }
        return components.map(String.init).joined(separator: ".")
    }
}
