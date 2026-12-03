//
//  DeviceLinkSettingsView.swift
//  IyanZign
//
//  Device-link controls: the loopback tunnel, pairing state, and the
//  just-in-time activation surface.
//

import SwiftUI

struct DeviceLinkSettingsView: View {
    @Environment(IZAppModel.self)
    private var model

    var body: some View {
        Form {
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
            Section("Status") {
                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Device link")
    }
}

#Preview {
    NavigationStack {
        DeviceLinkSettingsView()
            .environment(IZAppModel())
    }
}
