//
//  IZAppModel+Imports.swift
//  IyanZign
//
//  The import and signing half of the interface state: putting a package from
//  Files, a share sheet, or a direct link into the tray, running the tray
//  through the signer, and renewing what was signed before.
//

import Foundation
import IyanZignCore
import IyanZignShared
import Observation
import SwiftUI

extension IZAppModel {
    // MARK: - Unified import

    /// Put a package into the signing tray.
    func enqueuePackage(at url: URL) {
        let destination = uniqueImportURL(for: url.lastPathComponent)
        do {
            try copyItem(at: url, to: destination)
            signingQueue.append(IZSigningQueueItem(packageURL: destination))
            statusMessage = "Queued \(destination.lastPathComponent)."
            recordActivity(
                kind: .importFile,
                title: "Imported \(destination.lastPathComponent)",
                detail: "Added to the signing tray"
            )
            route = .library
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Put a package with its pre-flight choices into the signing tray.
    func enqueueConfiguredPackage(
        at url: URL,
        configuration: IZPreFlightConfiguration
    ) {
        let destination = uniqueImportURL(for: url.lastPathComponent)
        do {
            try copyItem(at: url, to: destination)
            signingQueue.append(
                IZSigningQueueItem(
                    packageURL: destination,
                    configuration: configuration
                )
            )
            statusMessage = "Configured \(destination.lastPathComponent)."
            route = .library
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Route one file from the unified importer or the share sheet.
    func importDroppedFile(_ url: URL) async {
        switch url.pathExtension.lowercased() {
        case "izlink":
            await importSharedLink(at: url)
        case "ipa":
            enqueuePackage(at: url)
        case "zip":
            await importArchive(at: url)
        case "p12", "pfx":
            do {
                let destination = uniqueImportURL(for: url.lastPathComponent)
                try copyItem(at: url, to: destination)
                pendingCertificateURL = destination
                route = .certificates
                statusMessage = "Unlock the imported signing archive."
            } catch {
                statusMessage = IZDiagnostics.describe(error)
            }
        case "mobileprovision":
            do {
                let data = try Data(contentsOf: url)
                var stored = IZCredentialVault.load() ?? IZStoredCredentials(
                    certificateArchive: Data(),
                    certificatePassword: "",
                    provisioningProfile: nil
                )
                stored.provisioningProfile = data
                try IZCredentialVault.store(stored)
                route = .certificates
                statusMessage = "Imported the provisioning profile."
            } catch {
                statusMessage = IZDiagnostics.describe(error)
            }
        case "dylib", "deb", "framework", "bundle":
            do {
                let destination = uniqueInjectionURL(for: url.lastPathComponent)
                try copyItem(at: url, to: destination)
                statusMessage = "Added \(destination.lastPathComponent) to the injection vault."
                recordActivity(
                    kind: .importFile,
                    title: "Added \(destination.lastPathComponent)",
                    detail: "Injection vault"
                )
            } catch {
                statusMessage = IZDiagnostics.describe(error)
            }
        case "json":
            route = .sources
        case IZBackupManager.fileExtension:
            route = .backup
        default:
            statusMessage = "That file type has no import destination."
        }
    }

    /// Read a link the share sheet left behind and act on what it turns out to be.
    private func importSharedLink(at url: URL) async {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            statusMessage = "A shared link could not be read."
            return
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            statusMessage = "A shared link was empty."
            return
        }
        switch await resolveDirectLink(text) {
        case .package(let package):
            await downloadDirectPackage(package)
        case .source(let feed):
            pendingSharedSource = feed
            route = .sources
            statusMessage = "\(feed.host() ?? "That feed") was shared with IyanZign."
        case .beta, .unknown:
            statusMessage = "That shared link is not something this build can import."
        }
    }

    /// Sign and install every queued package in order.
    func processSigningQueue() async {
        guard !isBusy, !signingQueue.isEmpty else {
            return
        }
        guard let stored = IZCredentialVault.load(), stored.hasCertificate else {
            statusMessage = "Import a signing certificate before starting the queue."
            route = .certificates
            return
        }
        guard let profileData = stored.provisioningProfile else {
            statusMessage = "Import a provisioning profile before starting the queue."
            route = .certificates
            return
        }
        guard let identity = signingIdentity(from: stored) else {
            return
        }
        isBusy = true
        defer { isBusy = false }
        let profileFacts = try? IZCredentialVault.describe(profile: profileData)
        for index in signingQueue.indices where signingQueue[index].stage != .ready {
            await runQueueItem(
                at: index,
                identity: identity,
                profileData: profileData,
                profileFacts: profileFacts
            )
        }
        persistSignedRecords()
        publishSharedState()
    }

    /// Load the identity the queue signs with, reporting why it could not.
    private func signingIdentity(from stored: IZStoredCredentials) -> IZCryptoIdentity? {
        do {
            return try IZCryptoIdentity(
                p12: stored.certificateArchive,
                password: stored.certificatePassword
            )
        } catch {
            statusMessage = IZDiagnostics.describe(error)
            return nil
        }
    }

    /// Sign, install, and record one queued package.
    private func runQueueItem(
        at index: Int,
        identity: IZCryptoIdentity,
        profileData: Data,
        profileFacts: IZProvisioningSummary?
    ) async {
        IZOperationActivityCenter.shared.start(
            operationID: signingQueue[index].id.uuidString,
            operation: "Sign",
            subject: signingQueue[index].packageURL.lastPathComponent,
            stage: "Preparing"
        )
        IZOperationActivityCenter.shared.update(progress: 0.05, stage: "Preparing")
        signingQueue[index].stage = .queued
        signingQueue[index].progress = 0.05
        signingQueue[index].detail = "Preparing"
        let sourceSize = (try? signingQueue[index].packageURL
            .resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let output = IZAppPaths.downloadsDirectory
            .appendingPathComponent("signed-\(UUID().uuidString)")
            .appendingPathExtension("ipa")
        do {
            try IZStorageBudget(
                at: IZAppPaths.downloadsDirectory,
                requiredBytes: IZStorageBudget.reservation(forPackageBytes: sourceSize)
            ).validate()
            signingQueue[index].stage = .signing
            signingQueue[index].progress = 0.2
            signingQueue[index].detail = "Signing"
            let preflight = try await IZPackagePreflight().apply(
                package: signingQueue[index].packageURL,
                configuration: signingQueue[index].configuration
            )
            let report = try await sign(
                preflight: preflight,
                output: output,
                identity: identity,
                profileData: profileData,
                profileFacts: profileFacts
            )
            signingQueue[index].stage = .installing
            signingQueue[index].progress = 0.8
            signingQueue[index].detail = "Installing"
            if let existing = applications.first(where: {
                $0.sourceBundleIdentifier == report.bundleIdentifier
            }) {
                try await runtime.remove(existing)
            }
            let app = try await runtime.install(package: output)
            applications = await runtime.installedApplications()
            recordSignature(of: report, app: app, output: output, profileFacts: profileFacts)
            completeQueueItem(at: index, app: app, report: report)
        } catch {
            IZOperationActivityCenter.shared.finish(stage: "Failed", failed: true)
            signingQueue[index].stage = .failed
            signingQueue[index].detail = IZDiagnostics.describe(error)
            statusMessage = signingQueue[index].detail
            recordActivity(
                kind: .failure,
                title: "Signing failed",
                detail: signingQueue[index].detail,
                succeeded: false
            )
        }
    }

    /// Close out one queue item after its package installed successfully.
    ///
    /// Kept separate from the signing body so the pipeline reads as one
    /// sequence of stages, and so the success bookkeeping stays in one place.
    private func completeQueueItem(
        at index: Int,
        app: IZVirtualApp,
        report: IZPackageSignReport
    ) {
        signingQueue[index].stage = .ready
        signingQueue[index].progress = 1
        signingQueue[index].detail = "Installed"
        statusMessage = "Signed and installed \(app.displayName)."
        recordActivity(
            kind: .sign,
            title: "Signed \(app.displayName)",
            detail: report.bundleIdentifier
        )
        recordActivity(
            kind: .install,
            title: "Installed \(app.displayName)",
            detail: "\(report.signedBinaries) binaries · \(report.signedSlices) slices"
        )
    }

    /// Sign the preflighted package, falling back to a CoreTrust export when the
    /// stored identity can no longer produce a valid CMS signature.
    private func sign(
        preflight: IZPreFlightResult,
        output: URL,
        identity: IZCryptoIdentity,
        profileData: Data,
        profileFacts: IZProvisioningSummary?
    ) async throws -> IZPackageSignReport {
        let signer = IZAppSigner()
        let smartFallback = UserDefaults.standard.bool(forKey: "IZSmartFallbackSigning")
        let cannotSign = !identity.isValid() || profileFacts?.isExpired == true
        if smartFallback && cannotSign {
            return try await signer.exportCoreTrust(
                package: preflight.packageURL,
                output: output
            )
        }
        let policy = IZRevocationPolicy(
            rawValue: UserDefaults.standard.string(forKey: "IZRevocationPolicy") ?? ""
        ) ?? .warn
        let request = IZPackageSignRequest(
            packageURL: preflight.packageURL,
            outputURL: output,
            identity: identity,
            profileData: profileData,
            entitlementsOverride: preflight.entitlementsOverride,
            verifyRevocation: true,
            revocationPolicy: policy
        )
        return try await signer.sign(request)
    }

    /// Remember what was signed so the renewal pass can find it again.
    private func recordSignature(
        of report: IZPackageSignReport,
        app: IZVirtualApp,
        output: URL,
        profileFacts: IZProvisioningSummary?
    ) {
        let record = IZSignedApplicationRecord(
            id: UUID(),
            displayName: app.displayName,
            bundleIdentifier: report.bundleIdentifier,
            packagePath: output.path,
            signedAt: Date(),
            expiresAt: profileFacts?.expirationDate
        )
        signedRecords.removeAll { $0.bundleIdentifier == record.bundleIdentifier }
        signedRecords.append(record)
    }

    /// Re-sign every retained package that expires within 48 hours.
    func renewAll() async {
        let expiring = signedRecords.filter(\.isExpiringSoon)
        guard !expiring.isEmpty else {
            statusMessage = "Nothing expires in the next 48 hours."
            return
        }
        var missing = 0
        for record in expiring {
            let package = URL(fileURLWithPath: record.packagePath)
            guard FileManager.default.fileExists(atPath: package.path) else {
                missing += 1
                continue
            }
            if !signingQueue.contains(where: { $0.packageURL == package }) {
                signingQueue.append(
                    IZSigningQueueItem(
                        packageURL: package,
                        displayName: record.displayName,
                        detail: "Renewal"
                    )
                )
            }
        }
        guard missing < expiring.count else {
            statusMessage = "The original packages are no longer on this device."
            return
        }
        await processSigningQueue()
    }

    // MARK: - Private

    private func uniqueImportURL(for name: String) -> URL {
        let directory = IZAppPaths.importsDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }

    private func uniqueInjectionURL(for name: String) -> URL {
        let directory = IZAppPaths.injectionVaultDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }

    private func copyItem(at source: URL, to destination: URL) throws {
        let accessing = source.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                source.stopAccessingSecurityScopedResource()
            }
        }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    private func importArchive(at url: URL) async {
        let destination = uniqueImportURL(for: url.lastPathComponent)
        do {
            try copyItem(at: url, to: destination)
            let data = try Data(contentsOf: destination)
            let extraction = IZAppPaths.importsDirectory
                .appendingPathComponent("expanded-\(UUID().uuidString)", isDirectory: true)
            try IZArchive.extractAll(data, to: extraction)
            let files = try filesRecursively(in: extraction)
            let archive = files.first { ["p12", "pfx"].contains($0.pathExtension.lowercased()) }
            let profile = files.first { $0.pathExtension.lowercased() == "mobileprovision" }
            let password = files.first { $0.pathExtension.lowercased() == "txt" }
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let archive {
                var stored = IZCredentialVault.load() ?? IZStoredCredentials(
                    certificateArchive: Data(),
                    certificatePassword: "",
                    provisioningProfile: nil
                )
                stored.certificateArchive = try Data(contentsOf: archive)
                stored.certificatePassword = password
                if let profile {
                    stored.provisioningProfile = try Data(contentsOf: profile)
                }
                try IZCredentialVault.store(stored)
                route = .certificates
                statusMessage = "Imported the certificate pack."
            } else {
                signingQueue.append(IZSigningQueueItem(packageURL: destination))
                route = .library
                statusMessage = "Queued \(destination.lastPathComponent)."
            }
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    private func filesRecursively(in directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return []
        }
        return enumerator.compactMap { $0 as? URL }.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    private func persistSignedRecords() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(signedRecords) else {
            return
        }
        UserDefaults.standard.set(data, forKey: Self.recordsKey)
    }
}
