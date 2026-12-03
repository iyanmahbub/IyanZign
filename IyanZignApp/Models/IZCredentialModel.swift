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
import LocalAuthentication
import Observation

/// One certificate/profile validation finding.
struct IZCredentialIssue: Identifiable, Sendable, Equatable {
    enum Severity: String, Sendable {
        case blocker
        case warning
    }

    let id: UUID
    let severity: Severity
    let message: String

    init(id: UUID = UUID(), severity: Severity, message: String) {
        self.id = id
        self.severity = severity
        self.message = message
    }
}

@MainActor
@Observable
final class IZCredentialModel {
    /// Facts about the stored certificate.
    private(set) var certificate: IZSigningCertificate?
    /// Facts about the stored provisioning profile.
    private(set) var profile: IZProvisioningSummary?
    /// Every certificate in the imported identity, leaf first.
    private(set) var identityCertificates: [IZX509Certificate] = []
    /// Provisioned device identifiers, when the profile names them.
    private(set) var provisionedDevices: [String] = []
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
    var revocationState: IZOCSPStatus.State = .unchecked
    /// Moment the revocation state was observed.
    var revocationCheckedAt: Date?
    /// Latest signed responder result.
    var revocationStatus: IZOCSPStatus?
    /// Policy applied when signing.
    var revocationPolicy: IZRevocationPolicy {
        didSet {
            UserDefaults.standard.set(revocationPolicy.rawValue, forKey: Self.policyKey)
        }
    }
    /// Upfront pair validation issues for the current identity.
    var pairIssues: [IZCredentialIssue] = []

    private static let policyKey = "IZRevocationPolicy"

    private var credentials: IZStoredCredentials?

    init() {
        revocationPolicy = IZRevocationPolicy(
            rawValue: UserDefaults.standard.string(forKey: Self.policyKey) ?? ""
        ) ?? .warn
        reload()
    }

    /// Read the vault and refresh the published facts.
    func reload(now: Date = Date()) {
        guard let stored = IZCredentialVault.load() else {
            credentials = nil
            certificate = nil
            profile = nil
            identityCertificates = []
            provisionedDevices = []
            hasCertificate = false
            hasProfile = false
            statusMessage = "No signing identity is stored."
            return
        }
        credentials = stored
        hasCertificate = stored.hasCertificate
        hasProfile = stored.provisioningProfile != nil
        certificate = try? IZCredentialVault.describe(stored: stored, now: now)
        if let data = stored.provisioningProfile {
            profile = try? IZCredentialVault.describe(profile: data, now: now)
            provisionedDevices = (try? IZProvisioningProfile(data: data))?.provisionedDevices ?? []
        } else {
            profile = nil
            provisionedDevices = []
        }
        if stored.hasCertificate,
           let identity = try? IZCredentialVault.identity(from: stored) {
            identityCertificates = identity.chain.compactMap { try? IZX509Certificate(certificate: $0) }
        } else {
            identityCertificates = []
        }
        _ = validatePair()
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
            let identity = try IZCredentialVault.identity(from: stored)
            let status = try await IZLiveOcspChecker().check(identity: identity)
            revocationState = status.state
            revocationStatus = status
            revocationCheckedAt = status.checkedAt
            statusMessage = "Certificate status: \(status.state.rawValue)."
        } catch {
            revocationState = .unknown
            revocationStatus = nil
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

    /// Validate the stored identity against a profile and target.
    func validatePair(
        bundleIdentifier: String = "",
        deviceUDID: String? = nil
    ) -> [IZCredentialIssue] {
        var issues: [IZCredentialIssue] = []
        guard let stored = credentials ?? IZCredentialVault.load() else {
            return [IZCredentialIssue(severity: .blocker, message: "No signing identity is stored.")]
        }
        guard stored.hasCertificate else {
            issues.append(IZCredentialIssue(severity: .blocker, message: "Import a PKCS #12 archive."))
            return issues
        }
        guard let identity = try? IZCredentialVault.identity(from: stored) else {
            pairIssues = [IZCredentialIssue(severity: .blocker, message: "The archive password is incorrect.")]
            return pairIssues
        }
        if !identity.isValid() {
            issues.append(IZCredentialIssue(severity: .blocker, message: "The signing certificate has expired."))
        }
        guard let profileData = stored.provisioningProfile else {
            issues.append(IZCredentialIssue(severity: .blocker, message: "Import a provisioning profile."))
            pairIssues = issues
            return issues
        }
        guard let profile = try? IZProvisioningProfile(data: profileData) else {
            return [IZCredentialIssue(severity: .blocker, message: "The provisioning profile cannot be read.")]
        }
        issues.append(contentsOf: pairingIssues(
            identity: identity,
            profile: profile,
            existing: issues,
            bundleIdentifier: bundleIdentifier,
            deviceUDID: deviceUDID
        ))
        pairIssues = issues
        return issues
    }

    /// Cross-check the identity against the profile, the target bundle, and the
    /// device. Each rule contributes at most one issue, so the caller can show
    /// every reason a pairing would fail instead of only the first.
    private func pairingIssues(
        identity: IZCryptoIdentity,
        profile: IZProvisioningProfile,
        existing: [IZCredentialIssue],
        bundleIdentifier: String,
        deviceUDID: String?
    ) -> [IZCredentialIssue] {
        var issues: [IZCredentialIssue] = []
        if !identity.isValid(), !existing.contains(where: { $0.message.contains("expired") }) {
            issues.append(
                IZCredentialIssue(
                    severity: .blocker,
                    message: "The signing certificate is outside its validity window."
                )
            )
        }
        if !profile.includes(certificate: identity.leafDER()) {
            issues.append(
                IZCredentialIssue(severity: .blocker, message: "The profile does not contain this certificate.")
            )
        }
        if !profile.isValid() {
            issues.append(IZCredentialIssue(severity: .blocker, message: "The provisioning profile has expired."))
        }
        if identity.teamIdentifier != nil,
           !profile.teamIdentifier.isEmpty,
           identity.teamIdentifier != profile.teamIdentifier {
            let team = identity.teamIdentifier ?? ""
            issues.append(
                IZCredentialIssue(
                    severity: .blocker,
                    message: "Certificate team \(team) differs from the profile team."
                )
            )
        }
        if !bundleIdentifier.isEmpty, !profile.covers(bundleIdentifier: bundleIdentifier) {
            issues.append(
                IZCredentialIssue(
                    severity: .blocker,
                    message: "The profile authorizes \(profile.bundleIdentifier), not \(bundleIdentifier)."
                )
            )
        }
        if let deviceUDID, !profile.includes(device: deviceUDID) {
            issues.append(
                IZCredentialIssue(
                    severity: .blocker,
                    message: "This device is not listed in the provisioning profile."
                )
            )
        }
        if profile.expiresSoon {
            issues.append(IZCredentialIssue(severity: .warning, message: "The profile expires within a week."))
        }
        return issues
    }

    /// Install an identity produced by the developer portal.
    func installProvisioned(_ identity: IZProvisionedIdentity) {
        var updated = credentials ?? IZStoredCredentials(
            certificateArchive: Data(),
            certificatePassword: "",
            provisioningProfile: nil
        )
        updated.certificateArchive = Data()
        updated.certificatePassword = ""
        updated.issuedCertificate = identity.certificate
        updated.issuedCertificateChain = identity.chain
        updated.issuedPrivateKeyTag = identity.privateKeyTag
        updated.provisioningProfile = identity.profile
        do {
            try IZCredentialVault.store(updated)
            credentials = updated
            hasCertificate = true
            hasProfile = true
            reload()
            statusMessage = "Issued \(identity.team.name) certificate and profile."
        } catch {
            statusMessage = IZDiagnostics.describe(error)
        }
    }

    /// Export a certificate archive to a temporary file after the device owner
    /// authenticates. Export is refused when the vault holds an issued
    /// certificate without an archive, because an issued certificate cannot be
    /// rebuilt into a transferable archive from the leaf alone.
    func exportCertificate() async -> URL? {
        guard let stored = credentials ?? IZCredentialVault.load(), stored.hasCertificate else {
            statusMessage = "There is no certificate to export."
            return nil
        }
        guard !stored.certificateArchive.isEmpty else {
            statusMessage = "This identity was issued on this device and has no archive to export."
            return nil
        }
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        do {
            let reason = "Export the IyanZign signing archive"
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
                statusMessage = "Authentication did not complete."
                return nil
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("IyanZign-\(UUID().uuidString)")
                .appendingPathExtension("p12")
            try stored.certificateArchive.write(to: url, options: .completeFileProtection)
            statusMessage = "Exported the encrypted signing archive."
            return url
        } catch {
            statusMessage = error.localizedDescription
            return nil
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
