//
//  BackupSettingsView.swift
//  IyanZign
//
//  Encrypted archive export. The archive is sealed locally with AES-GCM and
//  contains only the data the backup format allowlists.
//

import SwiftUI

struct BackupSettingsView: View {
    @Environment(IZAppModel.self)
    private var model
    @State private var password = ""

    var body: some View {
        Form {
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
            Section("Status") {
                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Encrypted backup")
    }
}

#Preview {
    NavigationStack {
        BackupSettingsView()
            .environment(IZAppModel())
    }
}
