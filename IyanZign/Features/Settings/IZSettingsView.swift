//
//  IZSettingsView.swift
//  IyanZign
//
//  Device, backup, and settings surfaces. Each action hands work to the model,
//  which delegates to an engine actor and reports the resulting stage.
//

import IyanZignCore
import SwiftUI

struct IZSettingsView: View {
    let route: IZRoute
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCredentialModel.self)
    private var credentials
    @State private var password = ""

    var body: some View {
        Form {
            switch route {
            case .device:
                deviceSection
            case .backup:
                backupSection
            case .home, .discover, .library, .sources, .certificates, .settings:
                aboutSection
            }
            statusSection
        }
        .formStyle(.grouped)
        .navigationTitle(route.title)
    }

    private var deviceSection: some View {
        Section("Device link") {
            LabeledContent("Tunnel", value: model.tunnelActive ? "Active" : "Stopped")
            Button(model.tunnelActive ? "Stop tunnel" : "Start tunnel") {
                Task {
                    if model.tunnelActive {
                        await model.stopTunnel()
                    } else {
                        await model.startTunnel()
                    }
                }
            }
            Button("Enable just-in-time compilation") {
                Task {
                    await model.enableJIT()
                }
            }
            LabeledContent("Just-in-time", value: model.jitStatus)
        }
    }

    private var backupSection: some View {
        Section("Encrypted archive") {
            SecureField("Archive password", text: $password)
            Button("Export runtime backup") {
                let destination = IZAppPaths.backupDirectory
                    .appendingPathComponent("runtime-\(Int(Date().timeIntervalSince1970)).izbackup")
                Task {
                    await model.exportBackup(to: destination, password: password)
                }
            }
            .disabled(password.count < 8)
            Text("The archive seals certificates, accounts, feeds, and containers with AES-GCM.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var aboutSection: some View {
        Section("Application") {
            LabeledContent("Bundle identifier", value: "com.iyanzign.app")
            LabeledContent("URL scheme", value: "iyanzign://")
            LabeledContent("Shared container", value: IZAppPaths.sharesContainer ? "Available" : "Local only")
            LabeledContent("Identity", value: credentials.certificate?.commonName ?? "Not loaded")
        }
    }

    private var statusSection: some View {
        Section("Status") {
            Text(model.statusMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    NavigationStack {
        IZSettingsView(route: .device)
            .environment(IZAppModel())
            .environment(IZCredentialModel())
    }
}
