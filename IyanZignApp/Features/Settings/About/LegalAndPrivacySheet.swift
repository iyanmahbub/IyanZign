//
//  LegalAndPrivacySheet.swift
//  IyanZign
//
//  License, privacy, and support-bundle disclosure. The export path is
//  deliberately allowlisted: no certificates, account material, identifiers,
//  network addresses, or catalog credentials can enter the archive.
//

import Foundation
import SwiftUI

struct SupportBundleSnapshot: Codable, Sendable {
    struct AppFacts: Codable, Sendable {
        let version: String
        let build: String
        let bundleIdentifier: String
        let channel: String
    }

    struct SystemFacts: Codable, Sendable {
        let operatingSystem: String
        let locale: String
        let timeZone: String
    }

    struct CatalogFacts: Codable, Sendable {
        let sources: Int
        let applications: Int
    }

    let generatedAt: Date
    let app: AppFacts
    let system: SystemFacts
    let catalogs: CatalogFacts
    let integrityReports: [IZIntegrityReport]
}

enum SupportBundleExporter {
    enum ExportError: LocalizedError {
        case archiveFailed(String)

        var errorDescription: String? {
            switch self {
            case .archiveFailed(let message):
                "The support bundle could not be created: \(message)"
            }
        }
    }

    @MainActor
    static func export(snapshot: SupportBundleSnapshot) throws -> URL {
        let fileManager = FileManager.default
        let staging = fileManager.temporaryDirectory
            .appendingPathComponent("IyanZign-Support-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: staging)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let diagnostics = try encoder.encode(snapshot)
        try diagnostics.write(to: staging.appendingPathComponent("diagnostics.json"), options: .atomic)

        let readme = """
IyanZign support bundle
======================

This archive contains an allowlisted diagnostics summary only.

Included:
- diagnostics.json: app version, build, channel, OS version, locale,
  time zone, catalog counts, and integrity reports.

Excluded by design:
- certificates, private keys, provisioning profiles, and account data
- Apple identifiers, device identifiers, serial numbers, and UDIDs
- IP addresses, host names, Wi-Fi names, and precise location
- catalog credentials, tokens, and private feed URLs
- documents, containers, and package contents

Review diagnostics.json before sharing. The archive was created locally
and has not been uploaded anywhere.
"""
        try readme.write(to: staging.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)

        let destination = fileManager.temporaryDirectory
            .appendingPathComponent("IyanZign-Support-\(Int(Date().timeIntervalSince1970)).zip")
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }

        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var copyError: Error?
        coordinator.coordinate(readingItemAt: staging, options: .forUploading, error: &coordinationError) { archive in
            do {
                try fileManager.copyItem(at: archive, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError {
            throw ExportError.archiveFailed(coordinationError.localizedDescription)
        }
        if let copyError {
            throw ExportError.archiveFailed(copyError.localizedDescription)
        }
        guard fileManager.fileExists(atPath: destination.path) else {
            throw ExportError.archiveFailed("the archive is missing")
        }
        return destination
    }
}

struct LegalAndPrivacySheet: View {
    @Environment(\.dismiss)
    private var dismiss
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator
    @Environment(IZCatalogModel.self)
    private var catalog

    @State private var supportBundle: URL?
    @State private var exportError: String?
    @State private var isExporting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    licenseSection
                    privacySection
                    supportSection
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Legal & Privacy")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 42))
                .foregroundStyle(.tint)
            Text("IyanZign")
                .font(.largeTitle.weight(.bold))
            Text("Version \(coordinator.currentVersion) · Build \(coordinator.currentBuild)")
                .foregroundStyle(.secondary)
        }
    }

    private var licenseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("License")
                .font(.title2.weight(.semibold))
            Text(
                "IyanZign is free software licensed under the GNU General Public License, " +
                "version 3.0. You may use, study, share, and improve it under those terms. " +
                "The complete license ships with the application and is available in the " +
                "project repository."
            )
                .fixedSize(horizontal: false, vertical: true)
            Text(
                "The software is provided without warranty of any kind, express or implied, " +
                "including merchantability, fitness for a particular purpose, and " +
                "noninfringement. You are responsible for complying with the terms of any " +
                "certificates, provisioning profiles, and catalogs you use."
            )
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link(
                "Read GNU GPL-3.0",
                destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")
                    ?? URL(fileURLWithPath: "/")
            )
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Privacy")
                .font(.title2.weight(.semibold))
            Label("Zero telemetry", systemImage: "antenna.radiowaves.left.and.right.slash")
                .font(.headline)
            Text(
                "IyanZign does not collect analytics, advertising identifiers, usage events, " +
                "crash reports, or diagnostics. There is no telemetry pipeline and no " +
                "third-party tracking SDK. Catalogs and packages are fetched only when you " +
                "ask for them, and package hashing happens locally with CryptoKit."
            )
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                privacyRow("Certificates and keys", "Stored in the app container and excluded from support bundles.")
                privacyRow("Feed subscriptions", "Stored locally. Public feeds are contacted directly by your device.")
                privacyRow("Integrity reports", "Kept locally and included only when you export a support bundle.")
                privacyRow(
                    "Network access",
                    "Used for catalog refreshes, downloads, update checks, and local device features."
                )
            }
        }
    }

    private func privacyRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Support bundle")
                .font(.title2.weight(.semibold))
            Text(
                "Export an allowlisted diagnostics summary as a ZIP. The archive contains " +
                "app version, build, channel, OS version, locale, time zone, catalog counts, " +
                "and integrity reports. Certificates, accounts, private keys, identifiers, " +
                "network addresses, and package contents are never included."
            )
                .fixedSize(horizontal: false, vertical: true)
            Button {
                isExporting = true
                exportError = nil
                Task {
                    do {
                        let snapshot = SupportBundleSnapshot(
                            generatedAt: Date(),
                            app: .init(
                                version: coordinator.currentVersion,
                                build: coordinator.currentBuild,
                                bundleIdentifier: "com.iyanzign.app",
                                channel: coordinator.channel.rawValue
                            ),
                            system: .init(
                                operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                                locale: Locale.current.identifier,
                                timeZone: TimeZone.current.identifier
                            ),
                            catalogs: .init(
                                sources: catalog.sources.count,
                                applications: catalog.catalog.entries.count
                            ),
                            integrityReports: coordinator.lastIntegrityReport.map { [$0] } ?? []
                        )
                        supportBundle = try SupportBundleExporter.export(snapshot: snapshot)
                    } catch {
                        exportError = error.localizedDescription
                    }
                    isExporting = false
                }
            } label: {
                Label(isExporting ? "Preparing…" : "Export support bundle", systemImage: "archivebox")
            }
            .disabled(isExporting)
            if let supportBundle {
                ShareLink(item: supportBundle) {
                    Label("Share \(supportBundle.lastPathComponent)", systemImage: "square.and.arrow.up")
                }
            }
            if let exportError {
                Text(exportError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }
}

#Preview {
    LegalAndPrivacySheet()
        .environment(AutoRenewalCoordinator())
        .environment(IZCatalogModel())
}
