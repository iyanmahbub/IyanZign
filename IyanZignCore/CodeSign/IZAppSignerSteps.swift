//
//  IZAppSignerSteps.swift
//  IyanZignCore
//
//  The individual steps of a signing pass: embedding the profile, sealing
//  bundles from the inside out, signing binaries, and packaging the result.
//

import CryptoKit
import Foundation

extension IZAppSigner {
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
                try signNestedBundle(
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
    private func signNestedBundle(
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
