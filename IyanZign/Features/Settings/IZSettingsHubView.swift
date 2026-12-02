//
//  IZSettingsHubView.swift
//  IyanZign
//
//  Settings is the hub for everything that is not a catalog destination: the
//  device link, the encrypted backup, and the build facts. Each row opens the
//  same screen the deep links select, so there is one implementation per topic.
//

import SwiftUI

struct IZSettingsHubView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZTabPreferences.self)
    private var preferences

    var body: some View {
        Form {
            Section("Device") {
                NavigationLink {
                    IZSettingsView(route: .device)
                } label: {
                    Label("Device link & just-in-time", systemImage: "cable.connector")
                }
                LabeledContent("Tunnel", value: model.tunnelActive ? "Active" : "Stopped")
            }
            Section("Data") {
                NavigationLink {
                    IZSettingsView(route: .backup)
                } label: {
                    Label("Encrypted backup", systemImage: "lock.doc")
                }
                LabeledContent("Catalog sources", value: "\(catalog.sources.count)")
            }
            Section("Catalog") {
                NavigationLink {
                    IZSourcesView()
                } label: {
                    Label("Manage sources", systemImage: "square.stack.3d.down.right")
                }
                LabeledContent("Applications", value: "\(catalog.catalog.entries.count)")
                if let updated = catalog.lastUpdated {
                    LabeledContent("Updated", value: updated.formatted(date: .abbreviated, time: .shortened))
                }
            }
            Section("Appearance") {
                NavigationLink {
                    IZTabCustomizationView()
                } label: {
                    Label("Tabs", systemImage: "rectangle.stack")
                }
                LabeledContent("Visible tabs", value: "\(preferences.visibleRoutes.count) of \(IZRoute.tabs.count)")
            }
            Section("Signing") {
                NavigationLink {
                    IZCertificatesView()
                } label: {
                    Label("Certificate pass", systemImage: "checkmark.seal")
                }
                LabeledContent(
                    "Certificate",
                    value: credentials.certificate?.statusLabel ?? "None stored"
                )
            }
            Section("About") {
                NavigationLink {
                    IZSettingsView(route: .settings)
                } label: {
                    Label("About IyanZign", systemImage: "info.circle")
                }
            }
            Section("Status") {
                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
    }
}

#Preview {
    NavigationStack {
        IZSettingsHubView()
            .environment(IZAppModel())
            .environment(IZCatalogModel())
            .environment(IZCredentialModel())
            .environment(IZTabPreferences())
    }
}
