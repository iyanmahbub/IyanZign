//
//  ReleaseChannelSettingsView.swift
//  IyanZign
//
//  Release train controls: channel selection, renewal cadence, update checks,
//  and the local integrity verifier.
//

import IyanZignCore
import SwiftUI
import UniformTypeIdentifiers

struct ReleaseChannelSettingsView: View {
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator
    @State private var isShowingIntegrity = false

    var body: some View {
        Form {
            Section("Release channel") {
                Picker("Channel", selection: Binding(
                    get: { coordinator.channel },
                    set: { coordinator.channel = $0 }
                )) {
                    ForEach(IZReleaseChannel.allCases) {
                        Text($0.title).tag($0)
                    }
                }
                Text(coordinator.channel.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LabeledContent("Installed", value: "\(coordinator.currentVersion) (\(coordinator.currentBuild))")
                if let latest = coordinator.latestVersion {
                    LabeledContent("Latest on channel", value: latest)
                }
                if let packageURL = coordinator.latestPackageURL {
                    Link("Download latest package", destination: packageURL)
                }
                if let channel = coordinator.latestChannel {
                    LabeledContent("Published on", value: channel.capitalized)
                }
            }

            Section("Automation") {
                Toggle("Automatic renewal", isOn: Binding(
                    get: { coordinator.automaticallyRenews },
                    set: { coordinator.automaticallyRenews = $0 }
                ))
                Toggle("Verify downloaded packages", isOn: Binding(
                    get: { coordinator.verifiesDownloads },
                    set: { coordinator.verifiesDownloads = $0 }
                ))
                if let next = coordinator.nextRenewalDate {
                    LabeledContent("Next renewal", value: next.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Check for updates") {
                    Task {
                        await coordinator.checkForUpdates()
                    }
                }
                if coordinator.latestPackageURL != nil {
                    Button("Download and verify the latest package") {
                        Task {
                            await coordinator.downloadAndVerifyLatestPackage()
                        }
                    }
                }
                if let size = coordinator.latestSize, size > 0 {
                    LabeledContent(
                        "Package size",
                        value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
                    )
                }
                if let minimum = coordinator.latestMinimumOS {
                    LabeledContent("Minimum OS", value: minimum)
                }
            }

            Section("Integrity") {
                Button("Verify a package") {
                    isShowingIntegrity = true
                }
                if let expected = coordinator.latestExpectedSHA256 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Published SHA-256")
                            .font(.subheadline.weight(.semibold))
                        Text(expected)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                if let report = coordinator.lastIntegrityReport {
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent("File", value: report.fileName)
                        Text(report.sha256)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Text(report.summary)
                            .font(.footnote)
                            .foregroundStyle(report.matches ? Color.secondary : Color.orange)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Status") {
                Text(coordinator.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let checked = coordinator.lastCheckedAt {
                    LabeledContent("Last checked", value: checked.formatted(date: .abbreviated, time: .shortened))
                }
                if let notes = coordinator.latestNotesURL {
                    Link("Release notes", destination: notes)
                }
            }
        }
        .navigationTitle("Release & Automation")
        .sheet(isPresented: $isShowingIntegrity) {
            NavigationStack {
                PackageIntegrityView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                isShowingIntegrity = false
                            }
                        }
                    }
            }
            .environment(coordinator)
        }
    }
}

struct PackageIntegrityView: View {
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator
    @State private var expectedDigest = ""
    @State private var isImporting = false
    @State private var isWorking = false
    @State private var importError: String?

    private var allowedTypes: [UTType] {
        var types: [UTType] = [.zip, .diskImage, .data]
        if let ipa = UTType(filenameExtension: "ipa") {
            types.append(ipa)
        }
        return types
    }

    var body: some View {
        Form {
            Section("Expected checksum") {
                TextField("64-character SHA-256", text: $expectedDigest)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                Text(
                    "Paste the value from the release SHA256SUMS file. Leave blank to compute " +
                    "a digest for later comparison."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Package") {
                Button {
                    isImporting = true
                } label: {
                    Label("Choose IPA, DMG, or ZIP", systemImage: "doc.badge.plus")
                }
                .disabled(isWorking)
                if isWorking {
                    ProgressView("Hashing locally…")
                }
                if let importError {
                    Text(importError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            if let report = coordinator.lastIntegrityReport {
                Section("Result") {
                    LabeledContent("File", value: report.fileName)
                    LabeledContent(
                        "Size",
                        value: ByteCountFormatter.string(fromByteCount: report.byteCount, countStyle: .file)
                    )
                    Text(report.sha256)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                    if report.expectedSHA256 != nil {
                        Label(
                            report.matches ? "Match" : "Mismatch",
                            systemImage: report.matches ? "checkmark.seal.fill" : "xmark.seal.fill"
                        )
                            .foregroundStyle(report.matches ? Color.green : Color.red)
                    }
                    Text(report.summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Privacy") {
                Text(
                    "The file is read on this device with CryptoKit. Nothing is uploaded. " +
                    "The digest can be compared with the published checksum or saved in a " +
                    "support bundle."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Package Integrity")
        .onAppear {
            if expectedDigest.isEmpty, let published = coordinator.latestExpectedSHA256 {
                expectedDigest = published
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: allowedTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else {
                    return
                }
                isWorking = true
                importError = nil
                Task {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer {
                        if accessing {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    await coordinator.verifyPackage(at: url, expectedSHA256: expectedDigest)
                    isWorking = false
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
    }
}

#Preview {
    NavigationStack {
        ReleaseChannelSettingsView()
            .environment(AutoRenewalCoordinator())
    }
}
