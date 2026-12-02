//
//  TunnelJITConsoleSheet.swift
//  IyanZign
//
//  One console for the loopback tunnel, just-in-time activation, the local OTA
//  manifest relay, and a wireless handoff to another device on the same network.
//

import IyanZignCore
import SwiftUI
import UniformTypeIdentifiers

struct TunnelJITConsoleSheet: View {
    private enum Transport: String, CaseIterable, Identifiable {
        case loopback
        case manifest

        var id: String { rawValue }
        var title: String {
            switch self {
            case .loopback: return "Silent Loopback"
            case .manifest: return "OTA Manifest"
            }
        }
    }

    @Environment(IZAppModel.self)
    private var model
    @Environment(\.dismiss)
    private var dismiss

    @State private var transport: Transport = .loopback
    @State private var server = IZLocalHTTPServer()
    @State private var isPickingPackage = false
    @State private var package: URL?
    @State private var bundleIdentifier = ""
    @State private var version = "1.0"
    @State private var title = "IyanZign Package"
    @State private var tvOSAddress = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Transport") {
                    Picker("Installer", selection: $transport) {
                        ForEach(Transport.allCases) { transport in
                            Text(transport.title).tag(transport)
                        }
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("Loopback", value: model.tunnelActive ? "Active" : "Stopped")
                    Button(model.tunnelActive ? "Stop Loopback Tunnel" : "Start Loopback Tunnel") {
                        Task {
                            if model.tunnelActive {
                                await model.stopTunnel()
                            } else {
                                await model.startTunnel()
                            }
                        }
                    }
                    .disabled(model.isBusy)
                }
                Section("Just-In-Time") {
                    LabeledContent("Status", value: model.jitStatus)
                    Button("Activate Cryptex / DDI JIT") {
                        Task {
                            await model.enableJIT()
                        }
                    }
                    .disabled(model.isBusy)
                }
                Section("OTA Manifest Relay") {
                    Button("Choose Package") {
                        isPickingPackage = true
                    }
                    if let package {
                        LabeledContent("Package", value: package.lastPathComponent)
                    }
                    TextField("Bundle identifier", text: $bundleIdentifier)
                        .autocorrectionDisabled()
                    TextField("Version", text: $version)
                    TextField("Title", text: $title)
                    Button(server.isRunning ? "Restart Local Relay" : "Start Local Relay") {
                        server.start()
                    }
                    if let manifestURL = server.manifestURL {
                        LabeledContent("Manifest", value: manifestURL.absoluteString)
                        IZQRCodeView(text: manifestURL.absoluteString)
                            .frame(maxWidth: 180)
                            .frame(maxWidth: .infinity)
                    }
                    if let lastError = server.lastError {
                        Text(lastError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Button("Write Manifest") {
                        writeManifest()
                    }
                    .disabled(package == nil || bundleIdentifier.isEmpty)
                }
                Section("Wireless Device Bridge") {
                    TextField("Device address", text: $tvOSAddress)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        #endif
                    Button("Share Relay with Device") {
                        shareRelay()
                    }
                    .disabled(tvOSAddress.isEmpty || server.manifestURL == nil)
                    Text(
                        "A paired device on the same network can open the relay address, then "
                            + "continue with the local installer."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Status") {
                    Text(model.statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Tunnel & JIT")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .fileImporter(
                isPresented: $isPickingPackage,
                allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]
            ) { result in
                if case .success(let url) = result {
                    package = url
                }
            }
        }
    }

    private func writeManifest() {
        guard let package else {
            return
        }
        do {
            let root = IZAppPaths.downloadsDirectory
            let destination = root.appendingPathComponent(package.lastPathComponent)
            if package.standardizedFileURL != destination.standardizedFileURL {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: package, to: destination)
            }
            server.useRoot(root)
            if !server.isRunning {
                server.start()
            }
            let manifest = try server.writeManifest(
                package: destination,
                bundleIdentifier: bundleIdentifier,
                version: version,
                title: title
            )
            model.statusMessage = "Manifest written to \(manifest.lastPathComponent)."
        } catch {
            model.statusMessage = IZDiagnostics.describe(error)
        }
    }

    private func shareRelay() {
        guard let manifest = server.manifestURL else {
            return
        }
        var components = URLComponents()
        components.scheme = "iyanzign"
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: manifest.absoluteString)]
        if let link = components.url {
            model.statusMessage = "Relay ready for \(tvOSAddress): \(link.absoluteString)"
        } else {
            model.statusMessage = "The relay link could not be built for \(tvOSAddress)."
        }
    }
}

#Preview {
    TunnelJITConsoleSheet()
        .environment(IZAppModel())
}
