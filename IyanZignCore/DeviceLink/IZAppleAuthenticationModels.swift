//
//  IZAppleAuthenticationModels.swift
//  IyanZignCore
//
//  Value types exchanged by the Apple account sign-in flow: the trusted phone
//  number, the pending and stored session records, the result of a sign-in
//  attempt, and the state of a saved session. The client that produces them
//  lives in IZAppleAuthentication.swift.
//

import Foundation

/// Phone number that can receive a second-factor code.
public struct IZTrustedPhone: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: Int
    public let numberWithDialCode: String
    public let obfuscatedNumber: String?
    public let pushMode: String?
    public let nonFTEU: Bool

    public init(
        id: Int,
        numberWithDialCode: String,
        obfuscatedNumber: String? = nil,
        pushMode: String? = nil,
        nonFTEU: Bool = false
    ) {
        self.id = id
        self.numberWithDialCode = numberWithDialCode
        self.obfuscatedNumber = obfuscatedNumber
        self.pushMode = pushMode
        self.nonFTEU = nonFTEU
    }
}

/// A sign-in that has passed the password proof and needs a second factor.
public struct IZApplePendingSession: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let appleID: String
    public let accountCountry: String?
    public var trustedPhones: [IZTrustedPhone]
    public var canUseTrustedDevice: Bool

    public init(
        id: UUID = UUID(),
        appleID: String,
        accountCountry: String? = nil,
        trustedPhones: [IZTrustedPhone] = [],
        canUseTrustedDevice: Bool = true
    ) {
        self.id = id
        self.appleID = appleID
        self.accountCountry = accountCountry
        self.trustedPhones = trustedPhones
        self.canUseTrustedDevice = canUseTrustedDevice
    }
}

/// Authenticated Apple account material.
public struct IZAppleSession: Codable, Sendable, Equatable {
    public let appleID: String
    public let sessionToken: String
    public let directoryServicesIdentifier: String
    public let accountCountry: String?
    public let trustToken: String?
    public let cookies: [String: String]
    public let authHeaders: [String: String]

    public init(
        appleID: String,
        sessionToken: String,
        directoryServicesIdentifier: String,
        accountCountry: String? = nil,
        trustToken: String? = nil,
        cookies: [String: String] = [:],
        authHeaders: [String: String] = [:]
    ) {
        self.appleID = appleID
        self.sessionToken = sessionToken
        self.directoryServicesIdentifier = directoryServicesIdentifier
        self.accountCountry = accountCountry
        self.trustToken = trustToken
        self.cookies = cookies
        self.authHeaders = authHeaders
    }

    /// Credentials for the developer services API.
    public func portalCredentials(teamIdentifier: String, teamName: String) -> IZPortalCredentials {
        IZPortalCredentials(
            appleID: appleID,
            directoryServicesIdentifier: directoryServicesIdentifier,
            sessionToken: sessionToken,
            teamIdentifier: teamIdentifier,
            teamName: teamName
        )
    }
}

/// Result of the password step.
public enum IZAppleSignInResult: Sendable, Equatable {
    case authenticated(IZAppleSession)
    case requiresTwoFactor(IZApplePendingSession)
}

/// Whether a saved session is still usable.
public enum IZAppleSessionState: String, Sendable {
    case valid
    case requiresTwoFactor
    case expired
}
