//
//  IZProvisioningWizardView.swift
//  IyanZign
//
//  Guided server setup, account verification, and certificate issuance. Each
//  step explains the one value it needs; failures stay on the current step.
//

import IyanZignCore
import SwiftUI

struct IZProvisioningWizardView: View {
    @Environment(\.dismiss)
    private var dismiss
    @Environment(IZCredentialModel.self)
    private var credentials
    let vault: IZAccountVaultModel
    let slot: IZAppleAccountSlot

    @State private var model = IZProvisioningWizardModel()
    @State private var selectedPhone: IZTrustedPhone?

    var body: some View {
        NavigationStack {
            Form {
                serverSection
                accountSection
                switch model.step {
                case .code:
                    verificationSection
                case .ready, .finished:
                    provisioningSection
                case .issuing:
                    Section {
                        HStack {
                            ProgressView()
                            Text("Issuing certificate and profile…")
                        }
                    }
                case .failed(let message):
                    Section("Recovery") {
                        Text(message)
                            .foregroundStyle(.red)
                        Text(
                            "Check the provisioning server, then retry. Existing account sessions "
                                + "and App ID assignments are kept."
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                case .credentials:
                    EmptyView()
                }
                Section("Status") {
                    Text(model.statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Certificate Setup")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                model.begin(vault: vault, slot: slot)
            }
        }
    }

    private var serverSection: some View {
        Section("Mac-backed provisioning") {
            TextField("Server URL", text: $model.serverURL)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
            Button("Test endpoints") {
                Task {
                    await model.benchmarkServers()
                }
            }
            .disabled(model.isWorking)
            if !model.benchmark.isEmpty {
                ForEach(model.benchmark) { result in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.server.host ?? result.server.absoluteString)
                            if let latency = result.latency {
                                Text("\(latency, format: .number.precision(.fractionLength(2))) s")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(
                            systemName: result.isHealthy
                                ? "checkmark.circle.fill"
                                : "xmark.circle.fill"
                        )
                        .foregroundStyle(result.isHealthy ? .green : .red)
                    }
                    .accessibilityLabel(
                        "\(result.server.absoluteString), "
                            + (result.isHealthy ? "healthy" : result.detail)
                    )
                }
            }
            Text(
                "Use the HTTPS URL from your Mac provisioning service. A local HTTP address "
                    + "is accepted when the Mac and this device share a network."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private var accountSection: some View {
        Section("Apple account") {
            TextField("Apple ID", text: $model.appleID)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                #endif
            SecureField("Password", text: $model.password)
            if model.step == .credentials || model.step == .failed("") {
                Button("Sign In") {
                    Task {
                        await model.signIn()
                    }
                }
                .disabled(model.isWorking || model.appleID.isEmpty || model.password.isEmpty)
            }
            if let pending = model.pending {
                Text(pending.appleID)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var verificationSection: some View {
        Section("Two-factor verification") {
            TextField("Six-digit code", text: $model.verificationCode)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .onChange(of: model.verificationCode) { _, value in
                    model.verificationCode = String(value.filter(\.isNumber).prefix(6))
                }
                .font(.body.monospacedDigit())
            Button("Verify") {
                Task {
                    await model.verify(vault: vault, phone: selectedPhone)
                }
            }
            .disabled(model.verificationCode.count != 6 || model.isWorking)
            if !model.trustedPhones.isEmpty {
                Picker("Delivery", selection: $selectedPhone) {
                    Text("Trusted device").tag(IZTrustedPhone?.none)
                    ForEach(model.trustedPhones) { phone in
                        Text(phone.numberWithDialCode).tag(Optional(phone))
                    }
                }
                if selectedPhone != nil {
                    HStack {
                        Button("Send SMS") {
                            Task {
                                await model.requestCode(phone: selectedPhone)
                            }
                        }
                        Button("Call") {
                            Task {
                                await model.requestCode(phone: selectedPhone, voice: true)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var provisioningSection: some View {
        Section("Signing identity") {
            TextField("Bundle identifier", text: $model.bundleIdentifier)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            TextField("Display name", text: $model.displayName)
            TextField("Device UDID", text: $model.deviceUDID)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .font(.body.monospaced())
            TextField("Device name", text: $model.deviceName)
            TextField("Team identifier (optional)", text: $model.teamIdentifier)
                .autocorrectionDisabled()
            Button("Issue Certificate and Profile") {
                Task {
                    do {
                        let identity = try await model.issue()
                        credentials.installProvisioned(identity)
                    } catch {
                        model.statusMessage = IZDiagnostics.describe(error)
                    }
                }
            }
            .disabled(model.isWorking || model.deviceUDID.isEmpty || model.bundleIdentifier.isEmpty)
            Text(
                "The private key is created in the keychain. The profile receives this "
                    + "device's identifier; App ID slots are recycled by the quota ledger."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}
