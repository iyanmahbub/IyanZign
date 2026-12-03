//
//  CatalogSourcesSettingsView.swift
//  IyanZign
//
//  Catalog and subscription summary. Source management stays in one place:
//  the Sources destination owns add, hide, remove, and import operations.
//

import SwiftUI

struct CatalogSourcesSettingsView: View {
    @Environment(IZCatalogModel.self)
    private var catalog

    var body: some View {
        Form {
            Section("Catalog") {
                LabeledContent("Subscriptions", value: "\(catalog.sources.count)")
                LabeledContent("Applications", value: "\(catalog.catalog.entries.count)")
                if let updated = catalog.lastUpdated {
                    LabeledContent("Updated", value: updated.formatted(date: .abbreviated, time: .shortened))
                }
            }
            Section {
                NavigationLink {
                    IZSourcesView()
                } label: {
                    Label("Manage sources", systemImage: "square.stack.3d.down.right")
                }
            } footer: {
                Text("The curated index ships with audited HTTPS endpoints. Added sources stay on this device.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Catalog & Sources")
    }
}

#Preview {
    NavigationStack {
        CatalogSourcesSettingsView()
            .environment(IZCatalogModel())
    }
}
