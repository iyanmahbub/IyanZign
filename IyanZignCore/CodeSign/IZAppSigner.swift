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
            revocation: .unknown,
            injectedLibraries: [],
            outputURL: output,
            packageBytes: packageBytes
        )
    }

    // MARK: - Steps

    /// Copy the profile beside the bundle's identifiers directory, which is
    /// where a provisioned application keeps `embedded.mobileprovision`.
    private func embed(profile: Data, in bundle: URL) throws {
        try profile.write(
            to: bundle.appendingPathComponent("embedded.mobileprovision"),
            options: .atomic
        )
    }

    private struct Counters {
        var binaries = 0
        var slices = 0
    }

    private struct BinaryTarget {
        let url: URL
        let isMain: Bool
        let entitlements: Data?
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
        /// Directory that holds `Payload` and any sibling metadata.
        let root: URL
        /// `Payload` directory of the package.
        let payload: URL
        /// Application bundle inside `Payload`.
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
        let entries = try fileManager.contentsOfDirectory(
            at: payload,
            includingPropertiesForKeys: [.isDirectoryKey]
        )
        let bundles = entries.filter { $0.pathExtension == "app" }
        guard bundles.count == 1, let bundle = bundles.first else {
            throw IZError.signing("package must carry exactly one application bundle")
        }
        // A `.ipa` may also carry `SwiftSupport`, `Symbols`, or a `Watch` folder
        // beside `Payload`; the bundle is the only entry this engine signs.
        return Unpacked(
            root: extracted,
            payload: payload,
            bundle: payload.appendingPathComponent(bundle.lastPathComponent)
        )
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
        [
            BinaryTarget(
                url: bundle.appendingPathComponent(facts.executable),
                isMain: true,
                entitlements: nil
            )
        ]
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
        try removeStaleSignature(in: bundle)
        try signNestedCode(in: bundle, identity: identity, algorithm: algorithm, adHoc: adHoc, into: &counters)
        for target in try binaryTargets(in: bundle, facts: facts) {
            let identifier = target.isMain
                ? facts.bundleIdentifier
                : target.url.deletingPathExtension().lastPathComponent
            let resourceDigest: Data?
            if target.isMain {
                let resources = try resourceSeal(
                    bundle: bundle,
                    executable: facts.executable,
                    algorithm: algorithm
                )
                resourceDigest = IZDigest.hash(resources, algorithm: algorithm)
            } else {
                resourceDigest = nil
            }
            counters.slices += try signBinary(
                at: target.url,
                identifier: identifier,
                isMain: target.isMain,
                identity: identity,
                entitlements: target.isMain ? entitlements : target.entitlements,
                algorithm: algorithm,
                adHoc: adHoc,
                resourceDirectoryDigest: resourceDigest
            )
            counters.binaries += 1
        }
        return counters
    }

    /// Sign deepest first: dylibs, frameworks, extensions, then the enclosing
    /// application. The `_CodeSignature` directories are removed first so a
    /// previous certificate never remains in the resource seal.
    private func signNestedCode(
        in bundle: URL,
        identity: IZCryptoIdentity?,
        algorithm: IZDigest.Algorithm,
        adHoc: Bool,
        into counters: inout Counters
    ) throws {
        let codeRoots = ["Frameworks", "PlugIns", "Watch", "Extensions", "XPCServices"]
        for rootName in codeRoots {
            let root = bundle.appendingPathComponent(rootName, isDirectory: true)
            guard fileManager.fileExists(atPath: root.path) else {
                continue
            }
            let entries = try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil
            )
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let ext = entry.pathExtension.lowercased()
                if ext == "dylib" {
                    counters.slices += try signBinary(
                        at: entry,
                        identifier: entry.deletingPathExtension().lastPathComponent,
                        isMain: false,
                        identity: identity,
                        entitlements: nil,
                        algorithm: algorithm,
                        adHoc: adHoc,
                        resourceDirectoryDigest: nil
                    )
                    counters.binaries += 1
                    continue
                }
                guard ["framework", "appex", "app", "xpc"].contains(ext) else {
                    continue
                }
                try signBundle(
                    entry,
                    identity: identity,
                    algorithm: algorithm,
                    adHoc: adHoc,
                    into: &counters
                )
            }
        }
    }

    /// Sign one nested bundle from the inside out.
    ///
    /// The nested code is sealed first, then the executable is signed with a
    /// resource digest that covers the seal, which is the order the platform
    /// validates after installation.
    private func signBundle(
        _ entry: URL,
        identity: IZCryptoIdentity?,
        algorithm: IZDigest.Algorithm,
        adHoc: Bool,
        into counters: inout Counters
    ) throws {
        let infoURL = entry.appendingPathComponent("Info.plist")
        guard let infoData = try? Data(contentsOf: infoURL),
              let info = try? PropertyListSerialization.propertyList(
                  from: infoData,
                  format: nil
              ) as? [String: Any],
              let executable = info["CFBundleExecutable"] as? String else {
            throw IZError.signing("nested code \(entry.lastPathComponent) has no executable")
        }
        let identifier = info["CFBundleIdentifier"] as? String
            ?? entry.deletingPathExtension().lastPathComponent
        try removeStaleSignature(in: entry)
        let nestedEntitlements = nestedEntitlements(in: entry)
        try signNestedCode(
            in: entry,
            identity: identity,
            algorithm: algorithm,
            adHoc: adHoc,
            into: &counters
        )
        let executableURL = entry.appendingPathComponent(executable)
        let resources = try resourceSeal(
            bundle: entry,
            executable: executable,
            algorithm: algorithm
        )
        counters.slices += try signBinary(
            at: executableURL,
            identifier: identifier,
            isMain: true,
            identity: identity,
            entitlements: nestedEntitlements,
            algorithm: algorithm,
            adHoc: adHoc,
            resourceDirectoryDigest: IZDigest.hash(resources, algorithm: algorithm)
        )
        counters.binaries += 1
    }

    private func resourceSeal(
        bundle: URL,
        executable: String,
        algorithm: IZDigest.Algorithm
    ) throws -> Data {
        let resources = try IZCodeResources.build(
            bundle: bundle,
            executable: executable,
            algorithm: algorithm
        )
        let directory = bundle.appendingPathComponent("_CodeSignature", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try resources.write(
            to: directory.appendingPathComponent("CodeResources"),
            options: .atomic
        )
        return resources
    }

    private func nestedEntitlements(in bundle: URL) -> Data? {
        let profileURL = bundle.appendingPathComponent("embedded.mobileprovision")
        guard let data = try? Data(contentsOf: profileURL),
              let profile = try? IZProvisioningProfile(data: data) else {
            return nil
        }
        return profile.entitlementsPlist
    }

    private func removeStaleSignature(in bundle: URL) throws {
        let directory = bundle.appendingPathComponent("_CodeSignature", isDirectory: true)
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // swiftlint:disable:next function_parameter_count
    private func signBinary(
        at url: URL,
        identifier: String,
        isMain: Bool,
        identity: IZCryptoIdentity?,
        entitlements: Data?,
        algorithm: IZDigest.Algorithm,
        adHoc: Bool,
        resourceDirectoryDigest: Data?
    ) throws -> Int {
        let binary = try Data(contentsOf: url)
        let slices = try IZMachO.slices(in: binary)
        var rewritten: [(slice: IZMachOSlice, data: Data)] = []
        for slice in slices {
            let sliceBytes = binary.subdata(in: slice.offset..<(slice.offset + slice.length))
            let padded = try sealedSlice(
                sliceBytes,
                request: SliceRequest(
                    url: url,
                    identifier: identifier,
                    isMain: isMain,
                    identity: identity,
                    entitlements: entitlements,
                    algorithm: algorithm,
                    adHoc: adHoc,
                    resourceDirectoryDigest: resourceDirectoryDigest
                )
            )
            rewritten.append((slice, padded))
        }
        let output = try IZMachO.universal(slices: rewritten)
        try output.write(to: url, options: .atomic)
        return slices.count
    }

    /// Seal one thin slice and embed its signature.
    ///
    /// The resource directory is re-sealed here and compared with the digest the
    /// caller supplied, so a bundle mutated mid-signature is rejected rather
    /// than sealed with a digest that no longer matches.
    private struct SliceRequest {
        let url: URL
        let identifier: String
        let isMain: Bool
        let identity: IZCryptoIdentity?
        let entitlements: Data?
        let algorithm: IZDigest.Algorithm
        let adHoc: Bool
        let resourceDirectoryDigest: Data?
    }

    private func sealedSlice(_ sliceBytes: Data, request: SliceRequest) throws -> Data {
        let url = request.url
        let identifier = request.identifier
        let isMain = request.isMain
        let identity = request.identity
        let entitlements = request.entitlements
        let algorithm = request.algorithm
        let adHoc = request.adHoc
        let resourceDirectoryDigest = request.resourceDirectoryDigest
        let clean = try IZMachO.strippingSignature(from: sliceBytes)
        let padded = Self.padded(clean, alignment: IZMachO.signatureAlignment)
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
            flags: adHoc ? IZCodeDirectory.flagAdHoc : 0,
            resourceDirectoryDigest: resourceDirectoryDigest
        )
        var blobs: [IZCodeDirectory.Slot: Data] = [.codeDirectory: directory]
        if let resourceDirectoryDigest {
            let resources = try resourceSeal(
                bundle: url.deletingLastPathComponent(),
                executable: url.lastPathComponent,
                algorithm: algorithm
            )
            guard IZDigest.equals(
                IZDigest.hash(resources, algorithm: algorithm),
                resourceDirectoryDigest
            ) else {
                throw IZError.signing("resource seal changed while the bundle was being signed")
            }
            blobs[.resourceDirectory] = resources
        }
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
        return try IZMachO.embedding(signature, in: padded)
    }

    /// Repack an unpacked package. Every entry beside `Payload` — symbols,
    /// Swift support libraries, metadata — is written back unchanged.
    private func repack(payload: Unpacked, to output: URL) throws -> Int {
        let archive = try IZArchive.archive(directoryAt: payload.root)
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
