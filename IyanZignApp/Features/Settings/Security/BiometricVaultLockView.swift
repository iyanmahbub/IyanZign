//
//  BiometricVaultLockView.swift
//  IyanZign
//
//  Opt-in device-owner gate for the certificate vault. Authentication uses
//  LocalAuthentication and the result never leaves the device.
//

import LocalAuthentication
import SwiftUI

@MainActor
enum BiometricVaultLock {
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return false
        }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return true
        } catch {
            return false
        }
    }
}

struct BiometricVaultLockView: View {
    @AppStorage("IZBiometricLockEnabled")
    private var isEnabled = false
    @State private var status = "Vault lock is off."
    @State private var isAuthenticating = false

    var body: some View {
        Form {
            Section("Vault lock") {
                Toggle("Require device authentication", isOn: $isEnabled)
                Text(
                    "When enabled, certificates and private keys require Face ID, Touch ID, " +
                    "or the device passcode before they are shown."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Test") {
                Button {
                    testUnlock()
                } label: {
                    Label(isAuthenticating ? "Authenticating…" : "Test unlock", systemImage: "lock.open")
                }
                .disabled(isAuthenticating)
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Vault Lock")
    }

    private func testUnlock() {
        isAuthenticating = true
        Task {
            let unlocked = await BiometricVaultLock.authenticate(reason: "Unlock the IyanZign certificate vault")
            status = unlocked ? "Authentication succeeded." : "Authentication was cancelled or is unavailable."
            isAuthenticating = false
        }
    }
}

#Preview {
    NavigationStack {
        BiometricVaultLockView()
    }
}
