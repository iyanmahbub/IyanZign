//
//  AnisetteFailoverSettingsView.swift
//  IyanZign
//
//  Provisioning endpoint rotation and failover policy for account operations.
//

import IyanZignCore
import SwiftUI

struct AnisetteFailoverSettingsView: View {
    @AppStorage("IZAnisetteServers")
    private var servers = ""
    @AppStorage("IZAnisetteFailoverEnabled")
    private var failoverEnabled = true
    @State private var status = "The default endpoint pool is active."

    private var endpoints: [URL] {
        servers
            .split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .compactMap(URL.init(string:))
    }

    var body: some View {
        Form {
            Section("Failover") {
                Toggle("Rotate unhealthy endpoints", isOn: $failoverEnabled)
                LabeledContent("Configured endpoints", value: "\(endpoints.count)")
                Text(
                    "Endpoints that throttle or fail are quarantined briefly while another " +
                    "endpoint serves the request."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Endpoint pool") {
                TextEditor(text: $servers)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 110)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Text("One HTTPS URL per line, or comma separated. Leave empty to use the built-in pool.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Apply endpoint pool") {
                    apply()
                }
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Anisette Failover")
    }

    private func apply() {
        guard endpoints.allSatisfy({ $0.scheme == "https" }) else {
            status = "Every endpoint must use HTTPS."
            return
        }
        let client = IZAnisetteClient(servers: endpoints)
        Task {
            await client.update(servers: endpoints)
            status = endpoints.isEmpty
                ? "The built-in endpoint pool is active."
                : "Applied \(endpoints.count) endpoint(s)."
        }
    }
}

#Preview {
    NavigationStack {
        AnisetteFailoverSettingsView()
    }
}
