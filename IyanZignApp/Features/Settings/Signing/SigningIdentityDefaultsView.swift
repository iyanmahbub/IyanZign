//
//  SigningSettingsView.swift
//  IyanZign
//
//  Signing identity summary and the entry point to the certificate pass.
//

import SwiftUI

struct SigningSettingsView: View {
    @Environment(IZCredentialModel.self)
    private var credentials

    var body: some View {
        Form {
            Section("Signing") {
                LabeledContent("Certificate", value: credentials.certificate?.statusLabel ?? "None stored")
                LabeledContent("Identity", value: credentials.certificate?.commonName ?? "Not loaded")
            }
            Section {
                NavigationLink {
                    IZCertificatesView()
                } label: {
                    Label("Certificate pass", systemImage: "checkmark.seal")
                }
            } footer: {
                Text("Imported identities are stored in the app container and excluded from support bundles.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Signing")
    }
}

#Preview {
    NavigationStack {
        SigningSettingsView()
            .environment(IZCredentialModel())
            .environment(IZAppModel())
    }
}
