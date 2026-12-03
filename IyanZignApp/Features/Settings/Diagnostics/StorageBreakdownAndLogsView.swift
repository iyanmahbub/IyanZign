//
//  SupportDiagnosticsView.swift
//  IyanZign
//
//  A redacted support bundle: an allowlisted diagnostics summary in a ZIP.
//  Certificates, accounts, private keys, identifiers, addresses, and package
//  contents never enter the archive.
//

import SwiftUI

struct SupportDiagnosticsView: View {
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator
    @Environment(IZCatalogModel.self)
    private var catalog

    @State private var supportBundle: URL?
    @State private var exportError: String?
    @State private var isExporting = false

    var body: some View {
        Form {
            Section("Diagnostics") {
                LabeledContent("Version", value: coordinator.currentVersion)
                LabeledContent("Build", value: coordinator.currentBuild)
                LabeledContent("Channel", value: coordinator.channel.title)
                LabeledContent("Catalog sources", value: "\(catalog.sources.count)")
                LabeledContent("Applications", value: "\(catalog.catalog.entries.count)")
            }
            Section("Support bundle") {
                Button {
                    exportBundle()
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
            Section("Privacy") {
                Text("The archive contains diagnostics.json and a README. It is created locally and is never uploaded.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Support & Diagnostics")
    }

    private func exportBundle() {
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
    }
}

#Preview {
    NavigationStack {
        SupportDiagnosticsView()
            .environment(AutoRenewalCoordinator())
            .environment(IZCatalogModel())
    }
}
