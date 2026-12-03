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
    @State private var benchmark: [IZAnisetteBenchmark] = []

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
                Button("Benchmark endpoints") {
                    Task {
                        let client = IZAnisetteClient(servers: endpoints)
                        benchmark = await client.benchmark()
                    }
                }
                .disabled(endpoints.isEmpty)
                if !benchmark.isEmpty {
                    ForEach(benchmark) { result in
                        HStack {
                            Text(result.server.host ?? result.server.absoluteString)
                            Spacer()
                            if let latency = result.latency {
                                Text("\(latency, format: .number.precision(.fractionLength(2))) s")
                                    .monospacedDigit()
                            }
                            Image(
                                systemName: result.isHealthy ? "checkmark.circle.fill" : "xmark.circle"
                            )
                            .foregroundStyle(result.isHealthy ? .green : .red)
                        }
                        .font(.caption)
                        .accessibilityLabel(
                            "\(result.server.absoluteString), "
                                + (result.isHealthy ? "healthy" : result.detail)
                        )
                    }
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
        guard endpoints.allSatisfy(Self.isPermitted) else {
            status = "Use HTTPS, or HTTP for a local provisioning address."
            return
        }
        let client = IZAnisetteClient(servers: endpoints)
        Task {
            await client.update(servers: endpoints)
            status = endpoints.isEmpty
                ? "No endpoint is configured. Add the Mac-backed service to enable account setup."
                : "Applied \(endpoints.count) endpoint(s)."
        }
    }

    private static func isPermitted(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else {
            return false
        }
        if scheme == "https" {
            return true
        }
        guard scheme == "http" else {
            return false
        }
        return host == "localhost"
            || host == "127.0.0.1"
            || host.hasSuffix(".local")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
    }
}

#Preview {
    NavigationStack {
        AnisetteFailoverSettingsView()
    }
}
