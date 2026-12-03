//
//  AdvancedSettingsView.swift
//  IyanZign
//
//  Advanced runtime facts and maintenance entry points. Nothing here changes
//  user data; the controls surface the same engine state as the primary tabs.
//

import SwiftUI

struct AdvancedSettingsView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCredentialModel.self)
    private var credentials

    var body: some View {
        Form {
            Section("Runtime") {
                LabeledContent("Shared container", value: IZAppPaths.sharesContainer ? "Available" : "Local only")
                LabeledContent("Tunnel", value: model.tunnelActive ? "Active" : "Stopped")
                LabeledContent("Just-in-time", value: model.jitStatus)
            }
            Section("Identity") {
                LabeledContent("Certificate", value: credentials.certificate?.commonName ?? "Not loaded")
                LabeledContent("Bundle identifier", value: "com.iyanzign.app")
            }
            Section("Maintenance") {
                NavigationLink {
                    DeviceLinkSettingsView()
                } label: {
                    Label("Device link & just-in-time", systemImage: "cable.connector")
                }
                NavigationLink {
                    ReleaseChannelSettingsView()
                } label: {
                    Label("Release channel & renewal", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Advanced")
    }
}

#Preview {
    NavigationStack {
        AdvancedSettingsView()
            .environment(IZAppModel())
            .environment(IZCredentialModel())
            .environment(AutoRenewalCoordinator())
    }
}
