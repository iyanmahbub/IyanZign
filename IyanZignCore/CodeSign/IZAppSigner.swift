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
    private let fileManager: FileManager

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

        var revocation = IZOCSPStatus.State.unknown
        if request.verifyRevocation {
            let status = try await ocsp.check(identity: request.identity)
            guard status.allowsSigning else {
                throw IZError.authentication("the signing certificate is \(status.state.rawValue)")
            }
            revocation = status.state
        }

        let entitlements = request.entitlementsOverride ?? profile.entitlementsPlist
        let injected = try IZTweakInjector.inject(
            request.tweaks,
            into: bundle,
            weakLibraryNames: request.weakTweakNames
        )
        try request.profileData.write(
            to: bundle.appendingPathComponent("embedded.mobileprovision"),
            options: .atomic
        )
        let counters = try signBundle(
            at: bundle,
            facts: facts,
            identity: request.identity,
            entitlements: entitlements,
            algorithm: request.algorithm,
            adHoc: false
        )
        let packageBytes = try repack(root: payload.root, to: request.outputURL)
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
        let packageBytes = try repack(root: payload.root, to: output)
        return IZPackageSignReport(
            bundleIdentifier: facts.bundleIdentifier,
            version: facts.version,
            signedBinaries: counters.binaries,
            signedSlices: counters.slices,
            profileName: "Permanent trust",
            teamIdentifier: "ad-hoc",
            revocation: .unknown,
            injectedLibraries: [],
            outputURL: output,
            packageBytes: packageBytes
        )
    }

    // MARK: - Steps

    private struct Counters {
        var binaries = 0
        var slices = 0
    }

    private struct BinaryTarget {
        let url: URL
        let isMain: Bool
    }

    private func makeWorkingDirectory() throws -> URL {
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("iyanzign-signing-\(UUID().uuidString)")
        do {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw IZError.io("working directory could not be created")
        }
        return root
    }

    private struct Unpacked {
        let root: URL
        let bundle: URL
    }

    private func unpack(_ package: URL, into workRoot: URL) throws -> Unpacked {
        let data: Data
        do {
            data = try Data(contentsOf: package)
        } catch {
            throw IZError.io("package \(package.lastPathComponent) could not be read")
        }
        let extracted = workRoot.appendingPathComponent("package")
        try IZArchive.extractAll(data, to: extracted)
        let payload = extracted.appendingPathComponent("Payload")
        guard fileManager.fileExists(atPath: payload.path) else {
            throw IZError.signing("package has no Payload directory")
        }
        let entries = try fileManager.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
        guard let bundle = entries.first(where: { $0.pathExtension == "app" }) else {
            throw IZError.signing("package has no application bundle")
        }
        guard entries.count == 1 else {
            throw IZError.signing("package holds \(entries.count) payload entries; exactly one is allowed")
        }
        return Unpacked(root: extracted, bundle: payload.appendingPathComponent(bundle.lastPathComponent))
    }

    private func validate(
        profile: IZProvisioningProfile,
        facts: IZBundleFacts,
        identity: IZCryptoIdentity
    ) throws {
        guard profile.covers(bundleIdentifier: facts.bundleIdentifier) else {
            throw IZError.signing(
                "profile \(profile.name) authorizes \(profile.bundleIdentifier), not \(facts.bundleIdentifier)"
            )
        }
        guard profile.isValid() else {
            throw IZError.signing("profile \(profile.name) has expired")
        }
        guard profile.includes(certificate: identity.leafDER()) else {
            throw IZError.signing("profile \(profile.name) does not embed the signing certificate")
        }
        if let team = identity.teamIdentifier, !profile.teamIdentifier.isEmpty, team != profile.teamIdentifier {
            throw IZError.signing("certificate team \(team) differs from profile team \(profile.teamIdentifier)")
        }
    }

    private func binaryTargets(in bundle: URL, facts: IZBundleFacts) throws -> [BinaryTarget] {
        var targets = [BinaryTarget(url: bundle.appendingPathComponent(facts.executable), isMain: true)]
        let frameworks = bundle.appendingPathComponent(IZTweakInjector.frameworksDirectory)
        if fileManager.fileExists(atPath: frameworks.path) {
            let entries = try fileManager.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil)
            for entry in entries where entry.pathExtension == "dylib" {
                targets.append(BinaryTarget(url: entry, isMain: false))
            }
        }
        return targets
    }

    private func signBundle(
        at bundle: URL,
        facts: IZBundleFacts,
        identity: IZCryptoIdentity?,
        entitlements: Data?,
        algorithm: IZDigest.Algorithm,
        adHoc: Bool
    ) throws -> Counters {
        var counters = Counters()
        for target in try binaryTargets(in: bundle, facts: facts) {
            let identifier = target.isMain
                ? facts.bundleIdentifier
                : target.url.deletingPathExtension().lastPathComponent
            counters.slices += try signBinary(
                at: target.url,
                identifier: identifier,
                isMain: target.isMain,
                identity: identity,
                entitlements: target.isMain ? entitlements : nil,
                algorithm: algorithm,
                adHoc: adHoc
            )
            counters.binaries += 1
        }
        return counters
    }

    // swiftlint:disable:next function_parameter_count
    private func signBinary(
        at url: URL,
        identifier: String,
        isMain: Bool,
        identity: IZCryptoIdentity?,
        entitlements: Data?,
        algorithm: IZDigest.Algorithm,
        adHoc: Bool
    ) throws -> Int {
        let binary = try Data(contentsOf: url)
        let slices = try IZMachO.slices(in: binary)
        var rewritten: [(slice: IZMachOSlice, data: Data)] = []
        for slice in slices {
            let sliceBytes = binary.subdata(in: slice.offset..<(slice.offset + slice.length))
            let padded = Self.padded(sliceBytes, alignment: IZMachO.signatureAlignment)
            let request = IZCodeDirectoryRequest(
                identifier: identifier,
                teamIdentifier: identity?.teamIdentifier,
                algorithm: algorithm,
                executableSegmentOffset: 0,
                executableSegmentLength: padded.count,
                isMainExecutable: isMain
            )
            let directory = try IZCodeDirectory.build(
                request,
                slice: padded,
                codeLimit: padded.count,
                flags: adHoc ? IZCodeDirectory.flagAdHoc : 0
            )
            var blobs: [IZCodeDirectory.Slot: Data] = [.codeDirectory: directory]
            if let entitlements {
                blobs[.entitlements] = IZCodeDirectory.entitlements(entitlements)
                blobs[.derEntitlements] = try IZCodeDirectory.derEntitlements(entitlements)
            }
            let prefix = try IZCodeDirectory.superBlob(blobs)
            var signature = prefix
            if !adHoc, let identity {
                let cms = try IZCMSSigner.detachedSignature(
                    content: prefix,
                    identity: identity,
                    algorithm: algorithm
                )
                blobs[.signature] = IZCodeDirectory.signatureBlob(cms: cms)
                signature = try IZCodeDirectory.superBlob(blobs)
            }
            rewritten.append((slice, try IZMachO.embedding(signature, in: padded)))
        }
        let output = try IZMachO.universal(slices: rewritten)
        try output.write(to: url, options: .atomic)
        return slices.count
    }

    private func repack(root: URL, to output: URL) throws -> Int {
        let archive = try IZArchive.archive(directoryAt: root)
        do {
            try fileManager.createDirectory(
                at: output.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try archive.write(to: output, options: .atomic)
        } catch {
            throw IZError.io("signed package could not be written")
        }
        return archive.count
    }

    private static func padded(_ data: Data, alignment: Int) -> Data {
        guard alignment > 1 else { return data }
        let remainder = data.count % alignment
        guard remainder != 0 else { return data }
        var output = data
        output.append(Data(repeating: 0, count: alignment - remainder))
        return output
    }
}
