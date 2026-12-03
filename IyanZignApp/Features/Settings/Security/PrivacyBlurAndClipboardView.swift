//
//  SecurityPrivacySettingsView.swift
//  IyanZign
//
//  Privacy posture and the legal surface: zero telemetry, local processing,
//  and an allowlisted support bundle.
//

import SwiftUI

struct SecurityPrivacySettingsView: View {
    @Environment(IZCatalogModel.self)
    private var catalog

    @State private var isShowingLegal = false

    var body: some View {
        Form {
            Section("Privacy") {
                Label("Zero telemetry", systemImage: "antenna.radiowaves.left.and.right.slash")
                Text(
                    "IyanZign collects no analytics, advertising identifiers, usage events, " +
                    "crash reports, or diagnostics. Catalogs and packages are fetched only " +
                    "when you ask for them."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Legal") {
                Button {
                    isShowingLegal = true
                } label: {
                    Label("License & Privacy", systemImage: "checkmark.shield")
                }
                LabeledContent("License", value: "GNU GPL-3.0")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Security & Privacy")
        .sheet(isPresented: $isShowingLegal) {
            LegalAndPrivacySheet()
                .environment(catalog)
        }
    }
}

#Preview {
    NavigationStack {
        SecurityPrivacySettingsView()
            .environment(AutoRenewalCoordinator())
            .environment(IZCatalogModel())
    }
}
