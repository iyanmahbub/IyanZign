//
//  IZProvisioningWizardModel.swift
//  IyanZign
//
//  The guided path from an Apple ID to a signing identity. The model owns one
//  authentication conversation, keeps the password only for its duration, and
//  stores the resulting session separately from the account password.
//

import Foundation
import IyanZignCore
import Observation

@MainActor
@Observable
final class IZProvisioningWizardModel {
    enum Step: Equatable {
        case credentials
        case code
        case ready
        case issuing
        case finished
        case failed(String)
    }

    var step: Step = .credentials
    var appleID = ""
    var password = ""
    var serverURL = ""
    var verificationCode = ""
    var deviceUDID = ""
    var deviceName = ""
    var bundleIdentifier = "com.iyanzign.signed"
    var displayName = "Signed App"
    var teamIdentifier = ""
    private(set) var trustedPhones: [IZTrustedPhone] = []
    private(set) var pending: IZApplePendingSession?
    private(set) var session: IZAppleSession?
    private(set) var benchmark: [IZAnisetteBenchmark] = []
    private(set) var isWorking = false
    var statusMessage = ""

    private var authenticationClient: IZAppleAuthenticationClient?
    private var anisette: IZAnisetteClient?
    private var slotID: UUID?

    var endpoints: [URL] {
        var values = UserDefaults.standard.string(forKey: "IZAnisetteServers") ?? ""
        if !serverURL.isEmpty {
            values += "\n" + serverURL
        }
        return Self.parseEndpoints(values)
    }

    /// Load the account password without exposing it to a view.
    func begin(vault: IZAccountVaultModel, slot: IZAppleAccountSlot) {
        slotID = slot.id
        appleID = slot.appleID
        password = vault.password(for: slot) ?? ""
        displayName = slot.label
        if let session = vault.session(for: slot) {
            self.session = session
            step = .ready
            statusMessage = "A saved session is available."
        }
    }

    /// Measure the configured endpoints before asking for credentials.
    func benchmarkServers() async {
        let list = endpoints
        guard !list.isEmpty else {
            statusMessage = "Add the Mac-backed provisioning server first."
            return
        }
        isWorking = true
        defer { isWorking = false }
        let client = IZAnisetteClient(servers: list)
        benchmark = await client.benchmark()
        if let best = benchmark.first(where: { $0.isHealthy }) {
            statusMessage = "Fastest healthy endpoint: \(best.server.host ?? best.server.absoluteString)."
        } else {
            statusMessage = "No endpoint produced a machine identity."
        }
    }

    /// Run the password exchange, reusing a saved session when it still works.
    func signIn() async {
        guard !endpoints.isEmpty else {
            fail("Add the Mac-backed provisioning server first.")
            return
        }
        guard !appleID.isEmpty, !password.isEmpty else {
            fail("Enter the Apple ID and password.")
            return
        }
        isWorking = true
        defer { isWorking = false }
        let client = IZAnisetteClient(servers: endpoints)
        let authentication = IZAppleAuthenticationClient(anisette: client)
        anisette = client
        authenticationClient = authentication
        do {
            if let existing = session {
                let state = try await authentication.sessionState(for: existing)
                switch state {
                case .valid:
                    step = .ready
                    statusMessage = "The saved session is ready."
                    return
                case .expired, .requiresTwoFactor:
                    break
                }
            }
            let result = try await authentication.signIn(
                appleID: appleID,
                password: password,
                trustTokens: session?.trustToken.map { [$0] } ?? []
            )
            switch result {
            case .authenticated(let session):
                self.session = session
                step = .ready
                statusMessage = "Signed in. The password proof was verified."
            case .requiresTwoFactor(let pending):
                self.pending = pending
                step = .code
                statusMessage = "A verification code is required."
                if let updated = try? await authentication.requestTrustedDeviceCode(for: pending) {
                    self.pending = updated
                    trustedPhones = updated.trustedPhones
                }
            }
        } catch {
            fail(IZDiagnostics.describe(error))
        }
    }

    /// Send a code to the selected phone, or to a trusted device when nil.
    func requestCode(phone: IZTrustedPhone? = nil, voice: Bool = false) async {
        guard let pending, let authenticationClient else {
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            if let phone {
                try await authenticationClient.requestPhoneCode(for: pending, phone: phone, voice: voice)
                statusMessage = "Code requested for \(phone.numberWithDialCode)."
            } else {
                self.pending = try await authenticationClient.requestTrustedDeviceCode(for: pending)
                statusMessage = "Check your trusted devices."
            }
        } catch {
            fail(IZDiagnostics.describe(error))
        }
    }

    /// Verify the six-digit code and store the resulting session.
    func verify(vault: IZAccountVaultModel, phone: IZTrustedPhone? = nil, voice: Bool = false) async {
        guard let pending, let authenticationClient, let slotID,
              let slot = vault.slots.first(where: { $0.id == slotID }) else {
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            let session = try await authenticationClient.verifyTwoFactor(
                pending,
                code: verificationCode,
                phone: phone,
                voice: voice
            )
            self.session = session
            vault.storeSession(session, for: slot)
            step = .ready
            statusMessage = "The session is trusted on this device."
        } catch {
            fail(IZDiagnostics.describe(error))
        }
    }

    /// Issue the certificate/profile pair and return it to the vault.
    func issue() async throws -> IZProvisionedIdentity {
        guard let session else {
            throw IZError.authentication("sign in before issuing a certificate")
        }
        guard !deviceUDID.isEmpty else {
            throw IZError.invalidInput("enter the device identifier to include in the profile")
        }
        guard let anisette else {
            throw IZError.unsupported("no provisioning server is configured")
        }
        step = .issuing
        isWorking = true
        defer { isWorking = false }
        let keyTag = "IyanZign-\(appleID)-\(bundleIdentifier)"
        let ledger = IZAppPaths.containerRoot
            .appendingPathComponent("AccountLedgers", isDirectory: true)
            .appendingPathComponent("\(slotID?.uuidString ?? "account").json")
        let coordinator = IZDeveloperProvisioningCoordinator(
            session: session,
            anisette: anisette,
            ledgerURL: ledger
        )
        do {
            let identity = try await coordinator.provision(
                bundleIdentifier: bundleIdentifier,
                displayName: displayName,
                deviceUDID: deviceUDID,
                deviceName: deviceName.isEmpty ? "iPhone" : deviceName,
                teamIdentifier: teamIdentifier.isEmpty ? nil : teamIdentifier,
                privateKeyTag: keyTag
            )
            step = .finished
            statusMessage = "Issued \(identity.team.name) certificate and profile."
            return identity
        } catch {
            step = .failed(IZDiagnostics.describe(error))
            throw error
        }
    }

    private func fail(_ message: String) {
        step = .failed(message)
        statusMessage = message
    }

    static func parseEndpoints(_ text: String) -> [URL] {
        text
            .split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .compactMap(URL.init(string:))
            .filter { url in
                guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else {
                    return false
                }
                if scheme == "https" {
                    return true
                }
                if scheme == "http" {
                    return host == "localhost"
                        || host == "127.0.0.1"
                        || host.hasSuffix(".local")
                        || host.hasPrefix("192.168.")
                        || host.hasPrefix("10.")
                }
                return false
            }
    }
}
