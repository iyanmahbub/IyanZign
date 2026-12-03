//
//  IZDeveloperProvisioningCoordinator.swift
//  IyanZignCore
//
//  End-to-end development identity. The coordinator picks a team, reserves a
//  reusable App ID slot, registers the device, issues a certificate for a
//  keychain key, and downloads a profile that covers the requested bundle.
//

import Foundation
import Security

/// Certificate, chain, key reference, and profile produced by the portal.
public struct IZProvisionedIdentity: Sendable, Equatable {
    public let certificate: Data
    public let chain: [Data]
    public let privateKeyTag: String
    public let profile: Data
    public let team: IZPortalTeam
    public let appID: IZPortalApplicationIdentifier
    public let device: IZPortalDevice

    public init(
        certificate: Data,
        chain: [Data],
        privateKeyTag: String,
        profile: Data,
        team: IZPortalTeam,
        appID: IZPortalApplicationIdentifier,
        device: IZPortalDevice
    ) {
        self.certificate = certificate
        self.chain = chain
        self.privateKeyTag = privateKeyTag
        self.profile = profile
        self.team = team
        self.appID = appID
        self.device = device
    }
}

/// Coordinates account-backed certificate and profile issuance.
public actor IZDeveloperProvisioningCoordinator {
    private let session: IZAppleSession
    private let anisette: IZAnisetteClient
    private let transport: any IZHTTPTransport
    private let ledgerURL: URL?
    private let now: @Sendable () -> Date

    public init(
        session: IZAppleSession,
        anisette: IZAnisetteClient,
        transport: any IZHTTPTransport = IZURLSessionTransport(),
        ledgerURL: URL? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.session = session
        self.anisette = anisette
        self.transport = transport
        self.ledgerURL = ledgerURL
        self.now = clock
    }

    /// Build a signing identity for `bundleIdentifier` on the selected team.
    public func provision(
        bundleIdentifier: String,
        displayName: String,
        deviceUDID: String,
        deviceName: String,
        teamIdentifier: String? = nil,
        privateKeyTag: String
    ) async throws -> IZProvisionedIdentity {
        guard !bundleIdentifier.isEmpty else {
            throw IZError.invalidInput("a bundle identifier is required")
        }
        guard !deviceUDID.isEmpty else {
            throw IZError.invalidInput("the device identifier is required")
        }
        let (portal, team) = try await authorizedPortal(session: session, teamIdentifier: teamIdentifier)
        let quota = IZAppIDQuotaManager(
            portal: portal,
            ledgerURL: ledgerURL,
            clock: now
        )
        let slot = try await quota.allocate(
            bundleIdentifier: bundleIdentifier,
            name: displayName.isEmpty ? bundleIdentifier : displayName,
            protectedBundleIdentifiers: [bundleIdentifier]
        )
        let device = try await portal.registerDevice(name: deviceName, udid: deviceUDID)
        let key: IZSigningKey
        if let existing = try? IZSigningKeyFactory.load(tag: privateKeyTag) {
            key = existing
        } else {
            key = try IZSigningKeyFactory.create(tag: privateKeyTag)
        }
        let request = try IZCertificateSigningRequest.make(
            commonName: displayName.isEmpty ? bundleIdentifier : displayName,
            key: key
        )
        let issued = try await portal.submitDevelopmentCertificate(
            csr: request.base64EncodedString()
        )
        let profile = try await portal.downloadProvisioningProfile(
            bundleIdentifier: slot.identifier,
            deviceIdentifiers: [device.identifier]
        )
        let parsed = try IZProvisioningProfile(data: profile)
        let (leaf, chain) = try matchingCertificate(
            issued: issued,
            profileCertificates: parsed.certificates,
            key: key
        )
        guard parsed.includes(certificate: leaf) else {
            throw IZError.authentication("the downloaded profile does not contain the issued certificate")
        }
        return IZProvisionedIdentity(
            certificate: leaf,
            chain: chain,
            privateKeyTag: privateKeyTag,
            profile: profile,
            team: team,
            appID: IZPortalApplicationIdentifier(
                identifier: slot.identifier,
                name: slot.displayName,
                bundleIdentifier: slot.bundleIdentifier
            ),
            device: device
        )
    }

    /// Build a portal client already scoped to the developer team to use.
    ///
    /// A team identifier supplied by the caller wins; otherwise the first team
    /// the account belongs to is selected, so a single-team account needs no
    /// extra configuration.
    private func authorizedPortal(
        session: IZAppleSession,
        teamIdentifier: String?
    ) async throws -> (IZDeveloperPortalClient, IZPortalTeam) {
        let directoryServices = session.directoryServicesIdentifier.isEmpty
            ? session.appleID
            : session.directoryServicesIdentifier
        let initial = IZPortalCredentials(
            appleID: session.appleID,
            directoryServicesIdentifier: directoryServices,
            sessionToken: session.sessionToken,
            teamIdentifier: teamIdentifier ?? "",
            teamName: ""
        )
        let portal = IZDeveloperPortalClient(
            credentials: initial,
            anisette: anisette,
            transport: transport
        )
        let teams = try await portal.listTeams()
        guard let team = teams.first(where: { $0.identifier == teamIdentifier }) ?? teams.first else {
            throw IZError.notFound("the account has no developer team")
        }
        let scoped = IZPortalCredentials(
            appleID: session.appleID,
            directoryServicesIdentifier: directoryServices,
            sessionToken: session.sessionToken,
            teamIdentifier: team.identifier,
            teamName: team.name
        )
        await portal.update(credentials: scoped)
        return (portal, team)
    }

    private func matchingCertificate(
        issued: Data,
        profileCertificates: [Data],
        key: IZSigningKey
    ) throws -> (leaf: Data, chain: [Data]) {
        let publicKey = try key.publicKeyDER()
        for certificate in profileCertificates {
            guard let parsed = SecCertificateCreateWithData(nil, certificate as CFData),
                  let certificateKey = SecCertificateCopyKey(parsed) else {
                continue
            }
            var failure: Unmanaged<CFError>?
            guard let candidate = SecKeyCopyExternalRepresentation(certificateKey, &failure) as Data? else {
                continue
            }
            if IZDigest.equals(candidate, publicKey) {
                return (certificate, profileCertificates.filter { !IZDigest.equals($0, certificate) })
            }
        }
        if SecCertificateCreateWithData(nil, issued as CFData) != nil {
            return (issued, profileCertificates)
        }
        throw IZError.protocolViolation("the portal did not return a certificate for this private key")
    }
}
