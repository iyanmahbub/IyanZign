//
//  EntitlementsAndPlistRulesView.swift
//  IyanZign
//
//  Package mutation defaults applied by the pre-flight signing pipeline.
//

import SwiftUI

struct EntitlementsAndPlistRulesView: View {
    @AppStorage("IZRemoveIncompatibleEntitlements")
    private var removeIncompatibleEntitlements = true
    @AppStorage("IZLiquidGlassCompatibility")
    private var liquidGlassCompatibility = true
    @AppStorage("IZPreserveBundleIdentifier")
    private var preserveBundleIdentifier = false

    var body: some View {
        Form {
            Section("Entitlements") {
                Toggle("Remove incompatible entitlements", isOn: $removeIncompatibleEntitlements)
                Toggle("Preserve bundle identifier", isOn: $preserveBundleIdentifier)
                Text("Private entitlements that the destination profile cannot authorize are removed before signing.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Info.plist") {
                Toggle("Liquid Glass compatibility key", isOn: $liquidGlassCompatibility)
                Text(
                    "The compatibility key is written only when the destination runtime " +
                    "needs it; existing application metadata is preserved."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Defaults") {
                LabeledContent("Signing style", value: "On-device")
                LabeledContent("Certificate source", value: "Credential vault")
                LabeledContent("Verification", value: "SHA-256 + code directory")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Entitlements & Plist")
    }
}

#Preview {
    NavigationStack {
        EntitlementsAndPlistRulesView()
    }
}
