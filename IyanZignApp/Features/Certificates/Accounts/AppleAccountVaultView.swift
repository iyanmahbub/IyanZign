//
//  AppleAccountVaultView.swift
//  IyanZign
//
//  Five isolated account slots, a per-account identifier quota ledger, and an
//  automatic slot chooser that reuses assignments before consuming new ones.
//

import IyanZignCore
import SwiftUI

struct AppleAccountVaultView: View {
    @Environment(IZCredentialModel.self)
    private var credentials
    @State private var vault = IZAccountVaultModel()
    @State private var isAdding = false
    @State private var verificationSlot: IZAppleAccountSlot?
    @State private var provisioningSlot: IZAppleAccountSlot?
    @State private var bundleToAssign = ""

    var body: some View {
        List {
            Section("Accounts") {
                if vault.slots.isEmpty {
                    ContentUnavailableView(
                        "No account slots",
                        systemImage: "person.crop.circle.badge.plus",
                        description: Text("Add up to five accounts. Passwords stay in separate Keychain items.")
                    )
                } else {
                    ForEach(vault.slots) { slot in
                        accountRow(slot)
                    }
                    .onDelete { offsets in
                        for index in offsets where vault.slots.indices.contains(index) {
                            vault.remove(vault.slots[index])
                        }
                    }
                }
                Button {
                    isAdding = true
                } label: {
                    Label("Add Account Slot", systemImage: "plus")
                }
                .disabled(vault.slots.count >= IZAccountVaultModel.capacity)
            }
            Section("Smart Slot Auto-Swapper") {
                TextField("Bundle identifier to assign", text: $bundleToAssign)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Button("Assign to Best Slot") {
                    _ = vault.smartSlot(for: bundleToAssign)
                }
                .disabled(bundleToAssign.isEmpty)
                if let active = vault.activeSlot {
                    LabeledContent("Active slot", value: active.label)
                }
            }
            Section("App ID Quota Recycling") {
                ForEach(vault.slots) { slot in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(slot.label)
                            Spacer(minLength: 8)
                            Text("\(slot.quotaUsed)/\(IZAccountVaultModel.weeklyQuota)")
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(
                            value: Double(slot.quotaUsed),
                            total: Double(IZAccountVaultModel.weeklyQuota)
                        )
                        .tint(slot.quotaRemaining == 0 ? .red : .accentColor)
                        if !slot.appIdentifiers.isEmpty {
                            ForEach(slot.appIdentifiers, id: \.self) { identifier in
                                HStack {
                                    Text(identifier)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Button("Recycle") {
                                        vault.recycle(bundleIdentifier: identifier)
                                    }
                                    .font(.caption2)
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("Status") {
                Text(vault.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Account Vault")
        .sheet(isPresented: $isAdding) {
            IZAccountEditorSheet { label, appleID, password, team in
                do {
                    try vault.add(
                        label: label,
                        appleID: appleID,
                        password: password,
                        teamIdentifier: team
                    )
                    isAdding = false
                } catch {
                    vault.statusMessage = IZDiagnostics.describe(error)
                }
            }
        }
        .sheet(item: $provisioningSlot) { slot in
            IZProvisioningWizardView(vault: vault, slot: slot)
                .environment(credentials)
        }
        .sheet(item: $verificationSlot) { slot in
                IZVerificationSheet { code in
                do {
                    try vault.completeVerification(code: code, for: slot)
                    verificationSlot = nil
                } catch {
                    vault.statusMessage = IZDiagnostics.describe(error)
                }
            }
        }
    }

    private func accountRow(_ slot: IZAppleAccountSlot) -> some View {
        Button {
            vault.activeSlotID = slot.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: slot.isVerified ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                    .foregroundStyle(slot.isVerified ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.label)
                        .foregroundStyle(.primary)
                    Text(slot.appleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Team \(slot.teamIdentifier.isEmpty ? "—" : slot.teamIdentifier)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                if vault.activeSlotID == slot.id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                }
                if !slot.isVerified {
                    Button("Verify") {
                        verificationSlot = slot
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                Button("Set Up") {
                    provisioningSlot = slot
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct IZAccountEditorSheet: View {
    @Environment(\.dismiss)
    private var dismiss
    let onSave: (String, String, String, String) -> Void

    @State private var label = ""
    @State private var appleID = ""
    @State private var password = ""
    @State private var team = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Account") {
                    TextField("Label", text: $label)
                    TextField("Email", text: $appleID)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        #endif
                    SecureField("Password", text: $password)
                    TextField("Team identifier (optional)", text: $team)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("The password is stored as its own Keychain item and is never written to preferences.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(label, appleID, password, team)
                    }
                    .disabled(appleID.isEmpty || password.isEmpty)
                }
            }
        }
    }
}

private struct IZVerificationSheet: View {
    @Environment(\.dismiss)
    private var dismiss
    let onVerify: (String) -> Void

    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Two-Factor Authentication") {
                    TextField("Six-digit code", text: $code)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onChange(of: code) { _, value in
                            code = String(value.filter(\.isNumber).prefix(6))
                        }
                }
                Section {
                    Text("The code confirms this session for the selected local account slot.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Verify Session")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Verify") {
                        onVerify(code)
                    }
                    .disabled(code.count != 6)
                }
            }
        }
    }
}
