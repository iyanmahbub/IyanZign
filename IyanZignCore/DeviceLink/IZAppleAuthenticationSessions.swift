//
//  IZAppleAuthenticationSessions.swift
//  IyanZignCore
//
//  Saved-session validation and the escrow proof used when a stored account
//  needs to regain its directory-services identity.
//

import CryptoKit
import Foundation

extension IZAppleAuthenticationClient {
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

    func completeEscrow(pendingState: inout PendingState, widgetKey: String) async throws {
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
