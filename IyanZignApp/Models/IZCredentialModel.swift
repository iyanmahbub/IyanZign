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
    /// A downloaded archive that still needs its password.
    var pendingArchiveData: Data?
    /// Profile downloaded alongside `pendingArchiveData`.
    var pendingProfileData: Data?
    /// Live revocation state from the most recent status check.
    var revocationState: IZOCSPStatus.State = .unknown
    /// Moment the revocation state was observed.
    var revocationCheckedAt: Date?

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

    /// Ask the certificate status responder whether the stored identity is valid.
    func checkRevocation() async {
        guard let stored = credentials ?? IZCredentialVault.load(), stored.hasCertificate else {
            revocationState = .unknown
            return
        }
        do {
            let identity = try IZCryptoIdentity(
                p12: stored.certificateArchive,
                password: stored.certificatePassword
            )
            let status = try await IZLiveOcspChecker().check(identity: identity)
            revocationState = status.state
            revocationCheckedAt = status.checkedAt
            statusMessage = "Certificate status: \(status.state.rawValue)."
        } catch {
            revocationState = .unknown
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Download and import a one-tap identity link.
    func importCertificate(
        from archiveURL: URL,
        provisionURL: URL?,
        password: String?
    ) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let archive = try await Self.data(from: archiveURL)
            let profile: Data?
            if let provisionURL {
                profile = try await Self.data(from: provisionURL)
            } else {
                profile = nil
            }
            if let password {
                _ = await importCertificate(archive: archive, password: password)
                if let profile {
                    _ = await importProfile(profile)
                }
                return
            }
            let imported = await importCertificate(archive: archive, password: "")
            if imported {
                if let profile {
                    _ = await importProfile(profile)
                }
            } else {
                pendingArchiveData = archive
                pendingProfileData = profile
                statusMessage = "Enter the password for the downloaded archive."
            }
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Finish a downloaded identity import with the password the user entered.
    func completePendingImport(password: String) async {
        guard let archive = pendingArchiveData else {
            return
        }
        let profile = pendingProfileData
        let imported = await importCertificate(archive: archive, password: password)
        if imported {
            if let profile {
                _ = await importProfile(profile)
            }
            pendingArchiveData = nil
            pendingProfileData = nil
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

    private static func data(from url: URL) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw IZError.transport("the identity link did not answer with a file")
        }
        return data
    }

    private func summary() -> String {
        [certificate?.commonName, profile?.name]
            .compactMap { $0 }
            .joined(separator: " · ")
            .isEmpty ? "No signing identity is stored." : "Signing material is ready."
    }
}
