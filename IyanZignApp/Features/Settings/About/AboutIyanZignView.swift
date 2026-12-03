//
//  AboutSettingsView.swift
//  IyanZign
//
//  The About surface is deliberately bordered: version, identity, license,
//  and release notes sit in separate cards so every fact is easy to scan.
//

import SwiftUI

struct AboutSettingsView: View {
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator
    @Environment(IZCredentialModel.self)
    private var credentials

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: IZDesign.sectionSpacing) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(IZDesign.accent)
                    Text("IyanZign")
                        .font(.largeTitle.weight(.bold))
                    Text("Version \(coordinator.currentVersion) · Build \(coordinator.currentBuild)")
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)

                VStack(alignment: .leading, spacing: 12) {
                    IZSectionHeading("Application", subtitle: "Identity and release facts.")
                    LabeledContent("Bundle identifier", value: "com.iyanzign.app")
                    LabeledContent("URL scheme", value: "iyanzign://")
                    LabeledContent("Release channel", value: coordinator.channel.title)
                    LabeledContent("Signing identity", value: credentials.certificate?.commonName ?? "Not loaded")
                }
                .izBorderedCard()

                VStack(alignment: .leading, spacing: 12) {
                    IZSectionHeading("Legal", subtitle: "Free software with no telemetry.")
                    LabeledContent("License", value: "GNU GPL-3.0")
                    Text(
                        "The complete license ships with the application. No analytics, " +
                        "tracking, or advertising identifiers are present."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .izBorderedCard()
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("About")
    }
}

#Preview {
    NavigationStack {
        AboutSettingsView()
            .environment(AutoRenewalCoordinator())
            .environment(IZCredentialModel())
    }
}
