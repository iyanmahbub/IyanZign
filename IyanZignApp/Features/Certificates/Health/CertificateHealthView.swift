//
//  CertificateHealthView.swift
//  IyanZign
//
//  The full health screen. It explains the state rather than only colouring it,
//  lists each validity window, and offers the one action that changes it.
//

import SwiftUI

struct CertificateHealthView: View {
    @Environment(IZCredentialModel.self)
    private var credentials

    private var snapshot: CertificateHealthSnapshot {
        .make(
            certificate: credentials.certificate,
            profile: credentials.profile,
            revocation: credentials.revocationState
        )
    }

    var body: some View {
        Form {
            Section {
                CertificateHealthCard(snapshot: snapshot)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section("Validity windows") {
                if snapshot.rings.isEmpty {
                    Text("No certificate is stored, so there is no validity window to show.")
                        .foregroundStyle(.secondary)
                }
                ForEach(snapshot.rings) { ring in
                    LabeledContent(ring.title) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(daysText(ring.daysRemaining))
                            Text(ring.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Revocation") {
                LabeledContent("State", value: revocationText)
                LabeledContent(
                    "Checked",
                    value: credentials.revocationCheckedAt?.formatted(date: .abbreviated, time: .shortened)
                        ?? "Never"
                )
                LabeledContent("Policy", value: credentials.revocationPolicy.title)
                if let status = credentials.revocationStatus {
                    LabeledContent("Responder", value: status.responder)
                }
            }
            Section {
                Button {
                    Task {
                        await credentials.checkRevocation()
                    }
                } label: {
                    Label("Check revocation now", systemImage: "arrow.clockwise")
                }
                .disabled(credentials.isBusy)
                NavigationLink {
                    SigningSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Manage identity",
                        systemImage: "checkmark.seal",
                        tint: SettingsTileLabel.Tint.signing
                    )
                }
            }
        }
        .navigationTitle("Certificate health")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    credentials.reload()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
            }
        }
    }

    private var revocationText: String {
        switch credentials.revocationState {
        case .good: "Valid"
        case .revoked: "Revoked"
        case .unknown: "Unknown"
        case .unchecked: "Not checked"
        }
    }

    private func daysText(_ days: Int?) -> String {
        guard let days else { return "Unknown" }
        if days < 0 { return "Expired \(abs(days)) days ago" }
        if days == 0 { return "Expires today" }
        return "\(days) days remaining"
    }
}
