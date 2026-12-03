//
//  IZAppSigner.swift
//  IyanZignCore
//
//  Package signing. The engine unpacks a package, validates the provisioning
//  profile against the bundle and the signing identity, checks revocation when
//  asked, injects any requested libraries, rewrites the code signature of every
//  Mach-O image, embeds the profile, and repacks the result.
//

import Foundation

/// One signing job.
public struct IZPackageSignRequest: Sendable {
    /// Package to sign.
    public var packageURL: URL
    /// Destination of the signed package.
    public var outputURL: URL
    /// Identity used for the CMS signature.
    public var identity: IZCryptoIdentity
    /// Provisioning profile that authorizes the bundle.
    public var profileData: Data
    /// Entitlements that replace the profile's own set.
    public var entitlementsOverride: Data?
    /// Libraries injected before signing.
    public var tweaks: [URL]
    /// Names from `tweaks` that should use a weak load command.
    public var weakTweakNames: Set<String>
    /// Whether the certificate is checked against Apple's responder.
    public var verifyRevocation: Bool
    /// Policy applied to the responder result.
    public var revocationPolicy: IZRevocationPolicy
    /// Digest algorithm used for the code directory.
    public var algorithm: IZDigest.Algorithm

    public init(
        packageURL: URL,
        outputURL: URL,
        identity: IZCryptoIdentity,
        profileData: Data,
        entitlementsOverride: Data? = nil,
        tweaks: [URL] = [],
        weakTweakNames: Set<String> = [],
        verifyRevocation: Bool = true,
        revocationPolicy: IZRevocationPolicy = .block,
        algorithm: IZDigest.Algorithm = .sha256
    ) {
        self.packageURL = packageURL
        self.outputURL = outputURL
        self.identity = identity
        self.profileData = profileData
        self.entitlementsOverride = entitlementsOverride
        self.tweaks = tweaks
        self.weakTweakNames = weakTweakNames
        self.verifyRevocation = verifyRevocation
        self.revocationPolicy = revocationPolicy
        self.algorithm = algorithm
    }
}

/// What the engine changed.
public struct IZPackageSignReport: Sendable, Equatable {
    /// Bundle identifier that was signed.
    public let bundleIdentifier: String
    /// Marketing version of the signed bundle.
    public let version: String
    /// Number of Mach-O images that were rewritten.
    public let signedBinaries: Int
    /// Number of architecture slices that were signed.
    public let signedSlices: Int
    /// Profile name that authorized the bundle.
    public let profileName: String
    /// Team the signature belongs to.
    public let teamIdentifier: String
    /// Revocation state observed before signing.
    public let revocation: IZOCSPStatus.State
    /// Libraries injected into the bundle.
    public let injectedLibraries: [String]
    /// Signed package.
    public let outputURL: URL
    /// Size of the signed package in bytes.
    public let packageBytes: Int
}

/// Signs application packages.
public actor IZAppSigner {
    private let ocsp: any IZOcspChecking
    let fileManager: FileManager

    /// Create an engine that consults `ocsp` for revocation.
    public init(ocsp: any IZOcspChecking = IZLiveOcspChecker(), fileManager: FileManager = .default) {
        self.ocsp = ocsp
        self.fileManager = fileManager
    }

    /// Sign a package with a certificate and its provisioning profile.
    public func sign(_ request: IZPackageSignRequest) async throws -> IZPackageSignReport {
        let workRoot = try makeWorkingDirectory()
        defer { try? fileManager.removeItem(at: workRoot) }
        let payload = try unpack(request.packageURL, into: workRoot)
        let bundle = payload.bundle
        let facts = try IZBundleFacts(bundle: bundle)
        let profile = try IZProvisioningProfile(data: request.profileData)
        try validate(profile: profile, facts: facts, identity: request.identity)

        // A responder that cannot answer leaves the state unchecked rather than
        // failing the job; only an observed revocation is actionable.
        var revocation = IZOCSPStatus.State.unchecked
        if request.verifyRevocation {
            let status = try? await ocsp.check(identity: request.identity)
            if let status {
                guard status.allowsSigning(policy: request.revocationPolicy) else {
                    throw IZError.authentication("the signing certificate is \(status.state.rawValue)")
                }
                revocation = status.state
            }
        }

        let entitlements = request.entitlementsOverride ?? profile.entitlementsPlist
        let injected = try IZTweakInjector.inject(
            request.tweaks,
            into: bundle,
            weakLibraryNames: request.weakTweakNames
        )
        // The profile is part of the bundle the signature seals: it must land
        // before `CodeResources` is written, otherwise the sealed resource list
        // describes a bundle that no longer matches what ships in the package.
        try embed(profile: request.profileData, in: payload.bundle)
        let counters = try signBundle(
            at: bundle,
            facts: facts,
            identity: request.identity,
            entitlements: entitlements,
            algorithm: request.algorithm,
            adHoc: false
        )
        let packageBytes = try repack(payload: payload, to: request.outputURL)
        return IZPackageSignReport(
            bundleIdentifier: facts.bundleIdentifier,
            version: facts.version,
            signedBinaries: counters.binaries,
            signedSlices: counters.slices,
            profileName: profile.name,
            teamIdentifier: request.identity.teamIdentifier ?? profile.teamIdentifier,
            revocation: revocation,
            injectedLibraries: injected,
            outputURL: request.outputURL,
            packageBytes: packageBytes
        )
    }

    /// Export a package with an ad-hoc signature that permanent trust accepts.
    public func exportCoreTrust(
        package: URL,
        output: URL,
        entitlements: Data? = nil
    ) async throws -> IZPackageSignReport {
        let workRoot = try makeWorkingDirectory()
        defer { try? fileManager.removeItem(at: workRoot) }
        let payload = try unpack(package, into: workRoot)
        let facts = try IZBundleFacts(bundle: payload.bundle)
        let counters = try signBundle(
            at: payload.bundle,
            facts: facts,
            identity: nil,
            entitlements: entitlements,
            algorithm: .sha256,
            adHoc: true
        )
        let packageBytes = try repack(payload: payload, to: output)
        return IZPackageSignReport(
            bundleIdentifier: facts.bundleIdentifier,
            version: facts.version,
            signedBinaries: counters.binaries,
            signedSlices: counters.slices,
            profileName: "Permanent trust",
            teamIdentifier: "ad-hoc",
            revocation: .unchecked,
            injectedLibraries: [],
            outputURL: output,
            packageBytes: packageBytes
        )
    }

}
