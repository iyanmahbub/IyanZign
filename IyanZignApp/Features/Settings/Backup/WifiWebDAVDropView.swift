//
//  WiFiWebDAVDropView.swift
//  IyanZign
//
//  Local transfer over the same network: a small HTTP and WebDAV surface over
//  the downloads folder, with the address and a QR code for another device.
//

import SwiftUI

struct WiFiWebDAVDropView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(\.dismiss)
    private var dismiss

    @State private var server = IZLocalHTTPServer()
    @State private var files: [URL] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Local transfer") {
                    LabeledContent("State", value: server.isRunning ? "Running" : "Stopped")
                    if let baseURL = server.baseURL {
                        LabeledContent("Address", value: baseURL.absoluteString)
                        IZQRCodeView(text: baseURL.absoluteString)
                            .frame(maxWidth: 180)
                            .frame(maxWidth: .infinity)
                    }
                    if let error = server.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Button(server.isRunning ? "Stop server" : "Start server") {
                        if server.isRunning {
                            server.stop()
                        } else {
                            server.start()
                        }
                        loadFiles()
                    }
                    Text("Devices on the same network can browse this folder and upload packages with WebDAV.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Shared files (\(files.count))") {
                    if files.isEmpty {
                        Text("No files are in the shared folder yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(files, id: \.path) { url in
                            HStack {
                                Label(url.lastPathComponent, systemImage: "doc")
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                ShareLink(item: url) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                Section("Status") {
                    Text(model.statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Wi-Fi Drop")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .task {
                loadFiles()
            }
            .onDisappear {
                server.stop()
            }
        }
    }

    private func loadFiles() {
        let directory = IZAppPaths.downloadsDirectory
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        )) ?? []
        files = contents.filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
