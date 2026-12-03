//
//  StudioWorkspaceView.swift
//  IyanZign
//
//  Package tooling workspace: preflight configuration, binary inspection, and
//  the reusable injection vault.
//

import SwiftUI

struct StudioWorkspaceView: View {
    var body: some View {
        List {
            Section("Workspace") {
                NavigationLink {
                    PackageXRayInspectorView()
                } label: {
                    Label("Package inspector", systemImage: "doc.viewfinder")
                }
                NavigationLink {
                    TweakVaultInjectorView()
                } label: {
                    Label("Tweak vault", systemImage: "shippingbox")
                }
            }
            Section("Pipeline") {
                Text(
                    "Choose a package from the Library to configure identity, entitlements, " +
                    "and injection before signing."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Studio")
    }
}

#Preview {
    NavigationStack {
        StudioWorkspaceView()
            .environment(IZAppModel())
    }
}
