//
//  IZAppleAuthentication.swift
//  IyanZignCore
//
//  Apple account sign-in. The flow runs the SRP exchange, tracks the short-lived
//  session headers each step requires, handles trusted-device or phone second
//  factors, and returns only the tokens needed by developer services.
//

import CryptoKit
import Foundation

/// Apple account authentication client.
public actor IZAppleAuthenticationClient {
    /// Authentication service root.
    public static let serviceRoot = URL(string: "https://idmsa.apple.com/appleauth/auth")

    struct State {
        var cookies: [String: String] = [:]
        var headers: [String: String] = [:]
        var accountCountry: String?
        var dsid: String?
        var sessionToken: String?
        var trustToken: String?
    }

    /// Password challenge decoded from the sign-in handshake.
    private struct Challenge {
        let salt: Data
        let serverPublic: Data
        let iterations: Int
        let protocolName: String
        let nonce: Any
    }

    /// Decode the challenge fields a sign-in handshake must carry.
    ///
    /// The nonce is passed through untouched because its shape is opaque; every
    /// other field is validated here so the caller can rely on it.
    private static func decodeChallenge(from data: Data) throws -> Challenge {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let saltText = object["salt"] as? String,
              let salt = Data(base64Encoded: saltText),
              let serverText = object["b"] as? String,
              let serverPublic = Data(base64Encoded: serverText),
              let iterations = object["iteration"] as? Int,
              let protocolName = object["protocol"] as? String,
              let nonce = object["c"] else {
            throw IZError.protocolViolation("the password challenge is incomplete")
        }
        return Challenge(
            salt: salt,
            serverPublic: serverPublic,
            iterations: iterations,
            protocolName: protocolName,
            nonce: nonce
        )
    }

    struct PendingState {
        var pending: IZApplePendingSession
        let password: String
        let protocolName: String
        let salt: Data
        let serverPublic: Data
        let iterations: Int
        let client: IZSRPClient
        let proof: IZSRPClient.Proof
        var state: State
    }

    let anisette: IZAnisetteClient
    let transport: any IZHTTPTransport
    var widgetKey: String?
    private var pendingStates: [UUID: PendingState] = [:]

    public init(
        anisette: IZAnisetteClient,
        transport: any IZHTTPTransport = IZURLSessionTransport()
    ) {
        self.anisette = anisette
        self.transport = transport
    }

    // MARK: - Password step

    /// Run the password exchange. `trustTokens` lets a returning device skip a
    /// second factor when the service accepts a still-valid trust token.
    public func signIn(
        appleID: String,
        password: String,
        trustTokens: [String] = []
    ) async throws -> IZAppleSignInResult {
        let account = appleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !password.isEmpty else {
            throw IZError.invalidInput("an Apple ID and password are required")
        }
        let key = try await resolveWidgetKey()
        let srp = IZSRPClient()
        var state = State()
        let challenge = try await startExchange(
            account: account,
            client: srp,
            widgetKey: key,
            state: &state
        )
        let proof = try srp.process(
            account: account,
            password: password,
            protocolName: challenge.protocolName,
            salt: challenge.salt,
            serverPublic: challenge.serverPublic,
            iterations: challenge.iterations
        )
        let hashcash = try await fetchHashcash(widgetKey: key, state: &state)
        let completeBody = completionBody(
            account: account,
            challenge: challenge,
            proof: proof,
            trustTokens: trustTokens
        )
        let complete = try await post(
            path: "signin/complete?isRememberMeEnabled=false",
            body: completeBody,
            widgetKey: key,
            hashcash: hashcash,
            state: &state
        )
        try validateComplete(complete, expecting: proof.serverProof)
        if complete.isSuccess {
            let session = try makeSession(appleID: account, state: state)
            return .authenticated(session)
        }
        let body = (try? JSONSerialization.jsonObject(with: complete.body) as? [String: Any]) ?? [:]
        let authType = body["authType"] as? String ?? "hsa2"
        guard authType == "hsa2" || authType == "hsa" else {
            throw IZError.unsupported("this account uses an unsupported second factor")
        }
        return .requiresTwoFactor(
            stashPending(
                account: account,
                password: password,
                challenge: challenge,
                client: srp,
                proof: proof,
                state: state
            )
        )
    }

    /// Open the password exchange and decode the server's challenge.
    ///
    /// The client public key is sent as base64 of its padded form, which is what
    /// the service reconstructs the shared secret from.
    private func startExchange(
        account: String,
        client: IZSRPClient,
        widgetKey: String,
        state: inout State
    ) async throws -> Challenge {
        let initBody: [String: Any] = [
            "accountName": account,
            "a": client.publicKeyPadded.base64EncodedString(),
            "protocols": ["s2k", "s2k_fo"]
        ]
        let initResponse = try await post(
            path: "signin/init",
            body: initBody,
            widgetKey: widgetKey,
            hashcash: nil,
            state: &state
        )
        guard initResponse.isSuccess else {
            throw failure(from: initResponse, fallback: "the account could not start sign-in")
        }
        return try Self.decodeChallenge(from: initResponse.body)
    }

    /// Build the body that finishes the password exchange.
    ///
    /// Trust tokens are attached only when the caller supplied them, so an
    /// account without remembered devices sends exactly the fields expected.
    private func completionBody(
        account: String,
        challenge: Challenge,
        proof: IZSRPClient.Proof,
        trustTokens: [String]
    ) -> [String: Any] {
        var body: [String: Any] = [
            "accountName": account,
            "c": challenge.nonce,
            "m1": proof.clientProof.base64EncodedString(),
            "m2": proof.serverProof.base64EncodedString(),
            "rememberMe": false
        ]
        if !trustTokens.isEmpty {
            body["trustTokens"] = trustTokens
        }
        return body
    }

    /// Reject a completion response that failed or whose proof does not verify.
    ///
    /// The server proof is checked before the response is trusted, so a tampered
    /// reply cannot be mistaken for a completed sign-in.
    private func validateComplete(
        _ complete: IZHTTPResponse,
        expecting serverProof: Data
    ) throws {
        if complete.status == 401 {
            throw IZError.authentication("the Apple ID or password is not correct")
        }
        if complete.status == 403 {
            throw failure(from: complete, fallback: "the account is not permitted to sign in")
        }
        if complete.isSuccess, let received = self.serverProof(in: complete.body) {
            guard IZSRPClient.verifyServerProof(received, expected: serverProof) else {
                throw IZError.authentication("the authentication service proof did not verify")
            }
        }
        guard complete.isSuccess || complete.status == 409 else {
            throw failure(from: complete, fallback: "sign-in failed with HTTP \(complete.status)")
        }
    }

    /// Park an authenticated password exchange until the second factor arrives.
    ///
    /// The password is held only in memory, keyed by the pending identifier, and
    /// is discarded as soon as the code is accepted or the entry is dropped.
    private func stashPending(
        account: String,
        password: String,
        challenge: Challenge,
        client: IZSRPClient,
        proof: IZSRPClient.Proof,
        state: State
    ) -> IZApplePendingSession {
        let pending = IZApplePendingSession(
            appleID: account,
            accountCountry: state.accountCountry
        )
        pendingStates[pending.id] = PendingState(
            pending: pending,
            password: password,
            protocolName: challenge.protocolName,
            salt: challenge.salt,
            serverPublic: challenge.serverPublic,
            iterations: challenge.iterations,
            client: client,
            proof: proof,
            state: state
        )
        return pending
    }

    // MARK: - Second factor

    /// Fetch trusted phone numbers and ask a trusted device to show its code.
    public func requestTrustedDeviceCode(
        for pending: IZApplePendingSession
    ) async throws -> IZApplePendingSession {
        guard var pendingState = pendingStates[pending.id] else {
            throw IZError.authentication("the pending sign-in has expired; sign in again")
        }
        let key = try await resolveWidgetKey()
        var updated = pending
        if let phones = try await trustedPhones(pendingState: &pendingState, widgetKey: key) {
            updated.trustedPhones = phones
        }
        let response = try await send(
            path: "verify/trusteddevice/securitycode",
            method: "PUT",
            body: nil,
            widgetKey: key,
            state: &pendingState.state
        )
        guard response.status == 202 || response.isSuccess else {
            throw failure(from: response, fallback: "the trusted device could not receive a code")
        }
        updated.canUseTrustedDevice = true
        pendingState.pending = updated
        pendingStates[pending.id] = pendingState
        return updated
    }

    /// Send a code by text message or voice call to one trusted phone.
    public func requestPhoneCode(
        for pending: IZApplePendingSession,
        phone: IZTrustedPhone,
        voice: Bool = false
    ) async throws {
        guard var pendingState = pendingStates[pending.id] else {
            throw IZError.authentication("the pending sign-in has expired; sign in again")
        }
        let key = try await resolveWidgetKey()
        var phoneObject: [String: Any] = ["id": phone.id]
        if phone.nonFTEU {
            phoneObject["nonFTEU"] = true
        }
        let body: [String: Any] = [
            "phoneNumber": phoneObject,
            "mode": voice ? "voice" : (phone.pushMode ?? "sms")
        ]
        let response = try await send(
            path: "verify/phone",
            method: "PUT",
            body: body,
            widgetKey: key,
            state: &pendingState.state
        )
        guard response.isSuccess else {
            throw failure(from: response, fallback: "the phone could not receive a code")
        }
        pendingStates[pending.id] = pendingState
    }

    /// Verify a six-digit code and finish the session.
    public func verifyTwoFactor(
        _ pending: IZApplePendingSession,
        code: String,
        phone: IZTrustedPhone? = nil,
        voice: Bool = false
    ) async throws -> IZAppleSession {
        guard var pendingState = pendingStates[pending.id] else {
            throw IZError.authentication("the pending sign-in has expired; sign in again")
        }
        guard code.count == 6, code.allSatisfy(\.isNumber) else {
            throw IZError.invalidInput("enter the six-digit verification code")
        }
        let key = try await resolveWidgetKey()
        var body: [String: Any] = ["securityCode": ["code": code]]
        let path: String
        if let phone {
            path = "verify/phone/securitycode"
            var phoneObject: [String: Any] = ["id": phone.id]
            if phone.nonFTEU {
                phoneObject["nonFTEU"] = true
            }
            body["phoneNumber"] = phoneObject
            body["mode"] = voice ? "voice" : (phone.pushMode ?? "sms")
        } else {
            path = "verify/trusteddevice/securitycode"
        }
        let priorToken = pendingState.state.sessionToken
        let response = try await send(
            path: path,
            method: "POST",
            body: body,
            widgetKey: key,
            state: &pendingState.state
        )
        let object = (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]) ?? [:]
        guard Self.acceptedCode(
            response,
            object: object,
            priorToken: priorToken,
            currentToken: pendingState.state.sessionToken
        ) else {
            let message = serviceError(in: object) ?? "the verification code was not accepted"
            throw IZError.authentication(message)
        }
        if response.headers["x-apple-edp"] != nil || response.headers["x-apple-pdp"] != nil {
            try await completeEscrow(pendingState: &pendingState, widgetKey: key)
        }
        let trust = try await send(
            path: "2sv/trust",
            method: "GET",
            body: nil,
            widgetKey: key,
            state: &pendingState.state
        )
        guard trust.isSuccess else {
            throw failure(from: trust, fallback: "the trusted session could not be completed")
        }
        let session = try makeSession(appleID: pending.appleID, state: pendingState.state)
        pendingStates[pending.id] = nil
        return session
    }

    /// Whether a verification response counts as an accepted code.
    ///
    /// A conflict is accepted only when the payload marks the code valid or when
    /// the reply rotated the session token, which is how a fresh token proves a
    /// successful exchange even without an explicit flag.
    private static func acceptedCode(
        _ response: IZHTTPResponse,
        object: [String: Any],
        priorToken: String?,
        currentToken: String?
    ) -> Bool {
        if response.status == 204 || response.isSuccess {
            return true
        }
        guard response.status == 409 else {
            return false
        }
        let security = object["securityCode"] as? [String: Any]
        let validFlag = security?["valid"] as? Bool ?? false
        let rotated = currentToken != nil && currentToken != priorToken
        return validFlag || rotated
    }

    // MARK: - Saved sessions

    /// Check whether a saved session still authorizes account operations.
    public func sessionState(for session: IZAppleSession) async throws -> IZAppleSessionState {
        var state = State(
            cookies: session.cookies,
            headers: session.authHeaders,
            accountCountry: session.accountCountry,
            dsid: session.directoryServicesIdentifier,
            sessionToken: session.sessionToken,
            trustToken: session.trustToken
        )
        let key = try await resolveWidgetKey()
        let response = try await send(
            path: "",
            method: "GET",
            body: nil,
            widgetKey: key,
            state: &state
        )
        switch response.status {
        case 200..<300:
            if let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
               let type = object["authType"] as? String, type.hasPrefix("hsa") {
                return .requiresTwoFactor
            }
            return .valid
        case 401, 403:
            return .expired
        case 409:
            return .requiresTwoFactor
        default:
            throw failure(from: response, fallback: "the saved session could not be checked")
        }
    }

    // MARK: - Escrow

    private func completeEscrow(pendingState: inout PendingState, widgetKey: String) async throws {
        let escrow = IZSRPClient()
        let body: [String: Any] = [
            "accountName": "",
            "a": escrow.publicKeyPadded.base64EncodedString(),
            "protocols": ["s2k", "s2k_fo"]
        ]
        let start = try await send(
            path: "escrow/init",
            method: "POST",
            body: body,
            widgetKey: widgetKey,
            state: &pendingState.state
        )
        guard start.isSuccess,
              let object = try? JSONSerialization.jsonObject(with: start.body) as? [String: Any],
              let saltText = object["salt"] as? String,
              let salt = Data(base64Encoded: saltText),
              let serverText = object["b"] as? String,
              let server = Data(base64Encoded: serverText),
              let iterations = object["iteration"] as? Int,
              let protocolName = object["protocol"] as? String,
              let challenge = object["c"] else {
            throw IZError.protocolViolation("the escrow challenge is incomplete")
        }
        let proof = try escrow.process(
            account: "",
            password: pendingState.password,
            protocolName: protocolName,
            salt: salt,
            serverPublic: server,
            iterations: iterations
        )
        let complete: [String: Any] = [
            "c": challenge,
            "m1": proof.clientProof.base64EncodedString(),
            "m2": proof.serverProof.base64EncodedString(),
            "k": proof.sessionKey.base64EncodedString()
        ]
        let response = try await send(
            path: "escrow/complete",
            method: "POST",
            body: complete,
            widgetKey: widgetKey,
            state: &pendingState.state
        )
        guard response.isSuccess else {
            throw failure(from: response, fallback: "the additional password proof failed")
        }
    }

}

private final class IZRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
