//
//  WalletCertificateCardView.swift
//  IyanZign
//
//  A wallet-style signing pass: the live revocation badge, team and serial, the
//  validity window, biometric protection, fallback behavior, and permanent
//  package export all live on one card.
//

import IyanZignCore
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

struct WalletCertificateCardView: View {
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZAppModel.self)
    private var model

    @AppStorage("IZBiometricVaultEnabled")
    private var biometricLock = true
    @AppStorage("IZSmartFallbackSigning")
    private var smartFallback = false

    @State private var isUnlocked = false
    @State private var authenticationMessage: String?
    @State private var isImportingPackage = false
    @State private var exportedPackage: URL?
    @State private var exportedArchive: URL?
    @State private var isExporting = false
    @State private var isShowingExportWarning = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                passCard
                if !isUnlocked && biometricLock {
                    lockedPanel
                } else {
                    controls
                }
            }
            .padding()
        }
        .navigationTitle("Certificate Wallet")
        .task {
            if !biometricLock {
                isUnlocked = true
            }
            if credentials.certificate != nil {
                await credentials.checkRevocation()
            }
        }
        .alert("Export signing archive?", isPresented: $isShowingExportWarning) {
            Button("Cancel", role: .cancel) {}
            Button("Export", role: .destructive) {
                Task {
                    exportedArchive = await credentials.exportCertificate()
                }
            }
        } message: {
            Text(
                "The archive contains the private key. Share it only with a device you own; "
                    + "the file remains encrypted with its original password."
            )
        }
        .fileImporter(
            isPresented: $isImportingPackage,
            allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]
        ) { result in
            if case .success(let url) = result {
                Task {
                    await export(url)
                }
            }
        }
    }

    // MARK: - Pass

    private var passCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("IyanZign Signing Pass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.78))
                    Text(credentials.certificate?.commonName ?? "No certificate")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "wallet.pass.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
            }
            HStack(spacing: 8) {
                statusBadge
                if let team = credentials.certificate?.teamIdentifier {
                    Text("Team \(team)")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.16), in: Capsule())
                }
            }
            .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 7) {
                detailRow("Serial", credentials.certificate?.serialNumber ?? "—")
                detailRow("Profile", credentials.profile?.name ?? "Not imported")
                detailRow("Coverage", credentials.profile?.coverageLabel ?? "—")
                detailRow(
                    "Expires",
                    credentials.certificate?.notAfter?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown"
                )
            }
            HStack(alignment: .center, spacing: 14) {
                expiryRing
                validityProgress
            }
        }
        .padding(20)
        .background(
            LinearGradient(
                colors: [.indigo, .purple, .pink.opacity(0.82)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.24), lineWidth: 0.7)
        )
        .shadow(color: .purple.opacity(0.25), radius: 20, y: 10)
        .redacted(reason: isUnlocked || !biometricLock ? [] : .placeholder)
    }

    private var statusBadge: some View {
        let state = credentials.revocationState
        let label: String
        let symbol: String
        switch state {
        case .good:
            label = "Valid"
            symbol = "checkmark.shield.fill"
        case .revoked:
            label = "Revoked"
            symbol = "xmark.shield.fill"
        case .unknown:
            label = "Unknown"
            symbol = "questionmark.shield"
        case .unchecked:
            label = "Unchecked"
            symbol = "shield.lefthalf.filled"
        }
        return Label(label, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.white.opacity(0.16), in: Capsule())
            .accessibilityLabel("Certificate status: \(label)")
    }

    private var expiryRing: some View {
        let start = credentials.certificate?.notBefore
        let end = credentials.certificate?.notAfter
        let fraction: Double
        if let start, let end, end > start {
            fraction = min(1, max(0, end.timeIntervalSinceNow / end.timeIntervalSince(start)))
        } else {
            fraction = 0
        }
        let days = credentials.certificate?.daysRemaining ?? 0
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.2), lineWidth: 6)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    days <= 7 ? Color.orange : Color.white,
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(max(0, days))")
                    .font(.caption.weight(.bold).monospacedDigit())
                Text("days")
                    .font(.system(size: 8))
            }
            .foregroundStyle(.white)
        }
        .frame(width: 58, height: 58)
        .accessibilityLabel("\(max(0, days)) days until certificate expiry")
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.white.opacity(0.7))
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .foregroundStyle(.white)
        }
        .font(.caption)
    }

    private var validityProgress: some View {
        let start = credentials.certificate?.notBefore
        let end = credentials.certificate?.notAfter
        let fraction: Double
        if let start, let end, end > start {
            fraction = min(1, max(0, end.timeIntervalSinceNow / end.timeIntervalSince(start)))
        } else {
            fraction = 0
        }
        return VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: fraction)
                .tint(.white)
            HStack {
                Text("Validity remaining")
                Spacer(minLength: 8)
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    // MARK: - Controls

    private var lockedPanel: some View {
        VStack(spacing: 12) {
            Image(systemName: "faceid")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("The signing vault is locked")
                .font(.headline)
            if let authenticationMessage {
                Text(authenticationMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Unlock with Biometrics") {
                Task {
                    await unlock()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 18))
    }

    private var controls: some View {
        VStack(spacing: 14) {
            Toggle(isOn: $biometricLock) {
                Label("Biometric vault lock", systemImage: "faceid")
            }
            .onChange(of: biometricLock) { _, enabled in
                if !enabled {
                    isUnlocked = true
                }
            }
            Toggle(isOn: $smartFallback) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smart Fallback Signing")
                    Text("Use permanent-trust export when the identity cannot sign.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Picker(
                "Revocation policy",
                selection: Binding(
                    get: { credentials.revocationPolicy },
                    set: { credentials.revocationPolicy = $0 }
                )
            ) {
                ForEach(IZRevocationPolicy.allCases) {
                    Text($0.title).tag($0)
                }
            }
            if let status = credentials.revocationStatus {
                VStack(alignment: .leading, spacing: 3) {
                    Label(
                        status.signatureVerified ? "Responder signature verified" : "Responder signature unverified",
                        systemImage: status.signatureVerified ? "checkmark.seal" : "questionmark.diamond"
                    )
                    if let date = status.revocationDate {
                        Text("Revoked \(date.formatted(date: .abbreviated, time: .shortened))")
                    }
                    if let reason = status.revocationReason {
                        Text(reason)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Button(role: .destructive) {
                isShowingExportWarning = true
            } label: {
                Label("Export Encrypted .p12", systemImage: "lock.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            if let exportedArchive {
                ShareLink(item: exportedArchive) {
                    Label("Share Signing Archive", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Button {
                isImportingPackage = true
            } label: {
                Label("Export Permanent .ipa", systemImage: "checkmark.seal")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isExporting)
            if isExporting {
                ProgressView("Preparing permanent package…")
            }
            if let exportedPackage {
                ShareLink(item: exportedPackage) {
                    Label("Share Exported Package", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Button("Refresh OCSP Status") {
                Task {
                    await credentials.checkRevocation()
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 18))
    }

    // MARK: - Actions

    private func unlock() async {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            authenticationMessage = error?.localizedDescription ?? "Biometric authentication is unavailable."
            return
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Unlock the IyanZign signing vault"
            )
            isUnlocked = success
            authenticationMessage = success ? nil : "Authentication did not complete."
        } catch {
            authenticationMessage = error.localizedDescription
        }
    }

    private func export(_ url: URL) async {
        isExporting = true
        defer { isExporting = false }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        exportedPackage = await model.exportPermanentPackage(from: url)
    }
}
