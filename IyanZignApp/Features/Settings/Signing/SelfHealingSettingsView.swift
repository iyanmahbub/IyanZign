//
//  SelfHealingSettingsView.swift
//  IyanZign
//
//  Self-heal is visible and controllable: what it will repair, why, whether it
//  runs automatically, and one button to run it now. Nothing about the feature
//  is hidden from the person who owns the device.
//

import SwiftUI

struct SelfHealingSettingsView: View {
    @Environment(SelfHealingService.self)
    private var healing
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZAppModel.self)
    private var model

    @State private var isRunning = false

    private var plans: [SelfHealPlan] {
        healing.coordinator.plans(
            certificate: credentials.certificate,
            profile: credentials.profile,
            revocation: credentials.revocationState,
            records: model.signedRecords,
            catalog: model.sharedCatalog
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Repair revoked or expired signatures automatically",
                    isOn: Binding(
                        get: { healing.coordinator.isEnabled },
                        set: { healing.coordinator.isEnabled = $0 }
                    )
                )
                LabeledContent(
                    "Last pass",
                    value: healing.coordinator.lastRunAt?.formatted(date: .abbreviated, time: .shortened)
                        ?? "Never"
                )
            } footer: {
                Text(
                    "A newly signed copy is installed when the certificate that signed an app expires, "
                        + "is revoked, or is replaced."
                )
            }
            Section("Queued repairs") {
                if plans.isEmpty {
                    Text("Nothing needs repair.")
                        .foregroundStyle(.secondary)
                }
                ForEach(plans) { plan in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(plan.displayName)
                        Text(plan.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(
                            plan.cachedPackage == nil
                                ? "Will redownload the release"
                                : "Will re-sign the stored package"
                        )
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let error = healing.coordinator.lastError {
                Section("Last failure") {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
            Section {
                Button {
                    isRunning = true
                    Task {
                        await healing.heal(credentials: credentials, host: model)
                        isRunning = false
                    }
                } label: {
                    Label("Repair now", systemImage: "wrench.and.screwdriver")
                }
                .disabled(isRunning || plans.isEmpty || !credentials.hasCertificate)
            }
        }
        .navigationTitle("Self-heal")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task {
                        await credentials.checkRevocation()
                    }
                } label: {
                    Label("Check revocation", systemImage: "shield.lefthalf.filled")
                }
            }
        }
    }
}
