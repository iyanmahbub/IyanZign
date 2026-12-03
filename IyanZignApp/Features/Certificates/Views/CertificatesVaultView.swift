//
//  IZCertificatesView.swift
//  IyanZign
//
//  The signing pass: what the certificate authorizes, when it expires, and what
//  the profile covers. Importing parses the material with the engine and keeps it
//  in the keychain; the screen only ever shows facts.
//

import IyanZignCore
import SwiftUI
import UniformTypeIdentifiers

struct IZCertificatesView: View {
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZAppModel.self)
    private var model
    @State private var isImportingArchive = false
    @State private var isImportingProfile = false
    @State private var pendingArchive: Data?
    @State private var isAskingPassword = false
    @State private var isCompletingRemote = false
    @State private var password = ""

    private var archiveTypes: [UTType] {
        [UTType(filenameExtension: "p12") ?? .data, UTType(filenameExtension: "pfx") ?? .data]
    }

    private var profileTypes: [UTType] {
        [UTType(filenameExtension: "mobileprovision") ?? .data]
    }

    var body: some View {
        Form {
            Section {
                CertificateHealthCard(
                    snapshot: .make(
                        certificate: credentials.certificate,
                        profile: credentials.profile,
                        revocation: credentials.revocationState
                    )
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                NavigationLink {
                    AppleAccountVaultView()
                        .environment(credentials)
                        .environment(model)
                } label: {
                    Label("Apple account vault", systemImage: "person.crop.circle.badge.key")
                }
                NavigationLink {
                    WalletCertificateCardView()
                        .environment(credentials)
                        .environment(model)
                } label: {
                    Label("Wallet & Permanent Export", systemImage: "wallet.pass")
                }
            }
            certificateSection
            profileSection
            validationSection
            identitySection
            deviceSection
            actionsSection
        }
        .navigationTitle("Certificates")
        .fileImporter(
            isPresented: $isImportingArchive,
            allowedContentTypes: archiveTypes
        ) { result in
            handleArchive(result)
        }
        .fileImporter(
            isPresented: $isImportingProfile,
            allowedContentTypes: profileTypes
        ) { result in
            handleProfile(result)
        }
        .sheet(isPresented: $isAskingPassword) {
            IZPasswordPromptSheet(password: $password) {
                Task {
                    await importArchive()
                }
            }
        }
        .sheet(isPresented: $isCompletingRemote) {
            IZPasswordPromptSheet(password: $password) {
                Task {
                    await credentials.completePendingImport(password: password)
                    password = ""
                    isCompletingRemote = false
                }
            }
        }
        .onChange(of: model.pendingCertificateURL) { _, url in
            guard let url else {
                return
            }
            pendingArchive = read(url)
            model.pendingCertificateURL = nil
            password = ""
            isAskingPassword = pendingArchive != nil
        }
        .onChange(of: credentials.pendingArchiveData) { _, data in
            guard data != nil else {
                return
            }
            password = ""
            isCompletingRemote = true
        }
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
        .task {
            credentials.reload()
        }
    }

    // MARK: - Sections

    private var certificateSection: some View {
        Section("Signing certificate") {
            if let certificate = credentials.certificate {
                passCard(
                    title: certificate.commonName,
                    subtitle: certificate.teamIdentifier.map { "Team \($0)" } ?? "No team identifier",
                    status: certificate.statusLabel,
                    isWarning: certificate.isExpired || certificate.expiresSoon,
                    rows: [
                        ("Serial", certificate.serialNumber),
                        ("Valid from", formatted(certificate.notBefore)),
                        ("Valid until", formatted(certificate.notAfter)),
                        ("Days left", certificate.daysRemaining.map(String.init) ?? "Unknown")
                    ]
                )
            } else {
                ContentUnavailableView {
                    Label("No certificate", systemImage: "checkmark.seal")
                } description: {
                    Text("Import a PKCS #12 archive to sign packages on this device.")
                }
            }
        }
    }

    private var profileSection: some View {
        Section("Provisioning profile") {
            if let profile = credentials.profile {
                passCard(
                    title: profile.name,
                    subtitle: profile.applicationIdentifier,
                    status: profile.statusLabel,
                    isWarning: profile.isExpired || profile.expiresSoon,
                    rows: [
                        ("Team", profile.teamIdentifier),
                        ("Coverage", profile.coverageLabel),
                        ("Debugging", profile.allowsDebugging ? "Allowed" : "Not allowed"),
                        ("Expires", formatted(profile.expirationDate))
                    ]
                )
            } else {
                ContentUnavailableView {
                    Label("No profile", systemImage: "doc.badge.gearshape")
                } description: {
                    Text("Import a `.mobileprovision` file to check the team, devices, and expiry.")
                }
            }
        }
    }

    private var validationSection: some View {
        Section("Signing readiness") {
            if credentials.pairIssues.isEmpty {
                Label("Certificate and profile can sign together", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else {
                ForEach(credentials.pairIssues) { issue in
                    Label(issue.message, systemImage: issue.severity == .blocker
                        ? "xmark.octagon.fill"
                        : "exclamationmark.triangle.fill")
                        .foregroundStyle(issue.severity == .blocker ? .red : .orange)
                        .font(.footnote)
                }
            }
            Button("Validate certificate and profile") {
                _ = credentials.validatePair()
            }
        }
    }

    @ViewBuilder private var identitySection: some View {
        if !credentials.identityCertificates.isEmpty {
            Section("Identity chain") {
                ForEach(Array(credentials.identityCertificates.enumerated()), id: \.offset) { index, certificate in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(certificate.commonName)
                            .font(.subheadline.weight(index == 0 ? .semibold : .regular))
                        HStack {
                            Text(certificate.organizationalUnit ?? "No team")
                            Spacer()
                            Text(validityLabel(for: certificate))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Text(certificate.serialNumber)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    /// One short label for a certificate's validity window.
    ///
    /// The formatted date is built separately because a single expression that
    /// mixes a ternary with string concatenation and a formatter call exceeds
    /// what the type checker will resolve inside a view body.
    private func validityLabel(for certificate: IZX509Certificate) -> String {
        guard let expiry = certificate.notAfter else {
            return "No stated expiry"
        }
        if expiry <= Date() {
            return "Expired"
        }
        let day = expiry.formatted(date: .abbreviated, time: .omitted)
        return "Valid until \(day)"
    }

    @ViewBuilder private var deviceSection: some View {
        if !credentials.provisionedDevices.isEmpty {
            Section("Provisioned devices (\(credentials.provisionedDevices.count))") {
                ForEach(credentials.provisionedDevices, id: \.self) { device in
                    Text(device)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var actionsSection: some View {
        Section("Vault") {
            Button {
                isImportingArchive = true
            } label: {
                Label("Import PKCS #12 archive", systemImage: "square.and.arrow.down")
            }
            Button {
                isImportingProfile = true
            } label: {
                Label("Import provisioning profile", systemImage: "doc.badge.plus")
            }
            if credentials.hasCertificate || credentials.hasProfile {
                Button(role: .destructive) {
                    credentials.removeAll()
                } label: {
                    Label("Remove stored credentials", systemImage: "trash")
                }
            }
        }
    }

    private func passCard(
        title: String,
        subtitle: String,
        status: String,
        isWarning: Bool,
        rows: [(String, String)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(status.uppercased())
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        isWarning ? Color.orange.opacity(0.18) : Color.green.opacity(0.18),
                        in: Capsule()
                    )
            }
            ForEach(rows.indices, id: \.self) { index in
                HStack {
                    Text(rows[index].0)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(rows[index].1)
                        .multilineTextAlignment(.trailing)
                }
                .font(.caption)
            }
        }
        .padding(4)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if credentials.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
            Text(credentials.statusMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Import

    private func handleArchive(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            guard let data = read(url) else {
                credentials.statusMessage = "That archive could not be read."
                return
            }
            pendingArchive = data
            password = ""
            isAskingPassword = true
        case .failure(let error):
            credentials.statusMessage = error.localizedDescription
        }
    }

    private func handleProfile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            guard let data = read(url) else {
                credentials.statusMessage = "That profile could not be read."
                return
            }
            Task {
                await credentials.importProfile(data)
            }
        case .failure(let error):
            credentials.statusMessage = error.localizedDescription
        }
    }

    private func importArchive() async {
        guard let archive = pendingArchive else { return }
        await credentials.importCertificate(archive: archive, password: password)
        pendingArchive = nil
        password = ""
    }

    private func read(_ url: URL) -> Data? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try? Data(contentsOf: url)
    }

    private func formatted(_ date: Date?) -> String {
        guard let date else { return "Unknown" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Password prompt for an encrypted archive.
struct IZPasswordPromptSheet: View {
    @Binding var password: String
    let onConfirm: () -> Void

    @Environment(\.dismiss)
    private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Archive password") {
                    SecureField("Password", text: $password)
                }
                Section {
                    Text(
                        "The password opens the archive once. "
                            + "The archive and the password are stored together in the keychain."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Unlock archive")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        dismiss()
                        onConfirm()
                    }
                    .disabled(password.isEmpty)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        IZCertificatesView()
            .environment(IZCredentialModel())
            .environment(IZAppModel())
    }
}
