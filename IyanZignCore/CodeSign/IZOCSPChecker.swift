//
//  IZOCSPChecker.swift
//  IyanZignCore
//
//  Live revocation checking. Apple revokes a certificate when the account asks
//  for it, and a revoked certificate signs packages that the device rejects on
//  first launch. The checker builds an OCSP request for the leaf certificate,
//  asks Apple's responder, and decodes the single response that answers it.
//

import CryptoKit
import Foundation

/// Result of one revocation check.
public struct IZOCSPStatus: Sendable, Equatable {
    /// Revocation state reported by the responder.
    public enum State: String, Sendable, CaseIterable {
        case good
        case revoked
        case unknown
    }

    /// State reported by the responder.
    public let state: State
    /// Moment the check completed.
    public let checkedAt: Date
    /// Responder that answered.
    public let responder: String

    public init(state: State, checkedAt: Date, responder: String) {
        self.state = state
        self.checkedAt = checkedAt
        self.responder = responder
    }

    /// Whether signing may continue.
    public var allowsSigning: Bool {
        state == .good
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
        let state = try IZLiveOcspChecker.decode(responseBody: response.body)
        return IZOCSPStatus(
            state: state,
            checkedAt: now(),
            responder: responder.host ?? "unknown"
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
        let request = IZDER.sequence([
            IZDER.sequence([
                IZDER.sequence([certificateIdentifier])
            ])
        ])
        return request
    }

    // MARK: - Response

    private static func decode(responseBody: Data) throws -> IZOCSPStatus.State {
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
        let parts = try responseData.children()
        guard let responses = parts.last else {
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
        switch entry[1].tagNumber {
        case 0: return .good
        case 1: return .revoked
        case 2: return .unknown
        default: return .unknown
        }
    }
}
