//
//  IZCredentialModel.swift
//  IyanZign
//
//  The signing identity as the interface sees it. Importing a `.p12` or a
//  `.mobileprovision` parses it with the engine, keeps the material in the
//  keychain, and publishes only the facts — so a screenshot of this screen can
//  never leak a private key.
//

import Foundation
import IyanZignCore
import Observation

@MainActor
@Observable
final class IZCredentialModel {
    /// Facts about the stored certificate.
    private(set) var certificate: IZSigningCertificate?
    /// Facts about the stored provisioning profile.
    private(set) var profile: IZProvisioningSummary?
    /// Whether an archive is stored.
    private(set) var hasCertificate = false
    /// Whether a profile is stored.
    private(set) var hasProfile = false
    /// One-line result of the last operation.
    var statusMessage = "No signing identity is stored."
    /// Whether an operation is running.
    private(set) var isBusy = false

    private var credentials: IZStoredCredentials?

    init() {
        reload()
    }

    /// Read the vault and refresh the published facts.
    func reload(now: Date = Date()) {
        guard let stored = IZCredentialVault.load() else {
            credentials = nil
            certificate = nil
            profile = nil
            hasCertificate = false
            hasProfile = false
            statusMessage = "No signing identity is stored."
            return
        }
        credentials = stored
        hasCertificate = stored.hasCertificate
        hasProfile = stored.provisioningProfile != nil
        certificate = try? IZCredentialVault.describe(
            archive: stored.certificateArchive,
            password: stored.certificatePassword,
            now: now
        )
        if let data = stored.provisioningProfile {
            profile = try? IZCredentialVault.describe(profile: data, now: now)
        } else {
            profile = nil
        }
        statusMessage = summary()
    }

    /// Import a PKCS #12 archive under `password`.
    @discardableResult
    func importCertificate(archive: Data, password: String) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            let facts = try IZCredentialVault.describe(archive: archive, password: password)
            var updated = credentials ?? IZStoredCredentials(
                certificateArchive: Data(),
                certificatePassword: "",
                provisioningProfile: nil
            )
            updated.certificateArchive = archive
            updated.certificatePassword = password
            try IZCredentialVault.store(updated)
            credentials = updated
            hasCertificate = true
            certificate = facts
            statusMessage = "Imported \(facts.commonName)."
            return true
        } catch {
            statusMessage = IZDiagnostics.describe(error)
            return false
        }
    }

    /// Import a provisioning profile.
    @discardableResult
    func importProfile(_ data: Data) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            let facts = try IZCredentialVault.describe(profile: data)
            var updated = credentials ?? IZStoredCredentials(
                certificateArchive: Data(),
                certificatePassword: "",
                provisioningProfile: nil
            )
            updated.provisioningProfile = data
            try IZCredentialVault.store(updated)
            credentials = updated
            hasProfile = true
            profile = facts
            statusMessage = "Imported \(facts.name)."
            return true
        } catch {
            statusMessage = IZDiagnostics.describe(error)
            return false
        }
    }

    /// Remove every stored credential.
    func removeAll() {
        do {
            try IZCredentialVault.remove()
            reload()
            statusMessage = "Removed the stored credentials."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    // MARK: - Private

    private func summary() -> String {
        [certificate?.commonName, profile?.name]
            .compactMap { $0 }
            .joined(separator: " · ")
            .isEmpty ? "No signing identity is stored." : "Signing material is ready."
    }
}
