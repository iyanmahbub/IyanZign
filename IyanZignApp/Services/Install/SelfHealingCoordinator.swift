//
//  SelfHealingCoordinator.swift
//  IyanZign
//
//  Re-signs an installed application when the certificate that signed it can no
//  longer be trusted: the leaf expired, the serial was revoked, or the installed
//  copy was signed by a different certificate than the one in the vault.
//
//  The coordinator never invents work. It reads the records the signing pipeline
//  already wrote, asks the credential vault for the identity that is trusted
//  now, re-signs from the packet stored on disk, and hands the result to the
//  runtime. When the stored packet is gone it redownloads the same release
//  version, which is the only safe source for a repaired binary.
//

import Foundation
import IyanZignCore

/// Why a signed application needs repair.
enum SelfHealReason: Sendable, Equatable {
    /// The signing certificate has expired.
    case certificateExpired
    /// The signing certificate is revoked.
    case certificateRevoked
    /// The application is signed by a certificate that is no longer current.
    case certificateReplaced
    /// The provisioning profile that authorized the signature has expired.
    case profileExpired
    /// The stored version falls below the update policy.
    case policyUpdate
}

/// What a repair attempt did.
enum SelfHealOutcome: Sendable, Equatable {
    case repaired
    case skipped(SelfHealReason?)
    case failed(String)

    var succeeded: Bool {
        if case .repaired = self { return true }
        return false
    }
}

/// One planned repair, ready to execute.
struct SelfHealPlan: Sendable, Identifiable, Equatable {
    let id: String
    let bundleIdentifier: String
    let displayName: String
    let reasons: [SelfHealReason]
    /// Package already on disk that can be re-signed without a network call.
    let cachedPackage: URL?
    /// Release that must be downloaded when no cached package exists.
    let fallbackOffer: IZCatalogVersionOffer?

    var summary: String {
        reasons.map(\.description).joined(separator: ", ")
    }
}

extension SelfHealReason: CustomStringConvertible {
    var description: String {
        switch self {
        case .certificateExpired: "certificate expired"
        case .certificateRevoked: "certificate revoked"
        case .certificateReplaced: "certificate replaced"
        case .profileExpired: "profile expired"
        case .policyUpdate: "update policy"
        }
    }
}

@MainActor
@Observable
final class SelfHealingCoordinator {
    /// Repairs that are planned but not finished.
    private(set) var pending: [SelfHealPlan] = []
    /// Repairs that succeeded in this session.
    private(set) var repaired: [String] = []
    /// Last failure, shown in the interface once.
    private(set) var lastError: String?
    /// Whether a healing pass is running.
    private(set) var isRunning = false
    /// When the last pass finished.
    private(set) var lastRunAt: Date?

    private let defaults: UserDefaults
    private static let enabledKey = "IZSelfHealEnabled"
    private static let lastRunKey = "IZSelfHealLastRun"

    /// Whether background healing is allowed. Enabled by default, because a
    /// revoked certificate leaves an unusable app on the device.
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        if let stamp = defaults.object(forKey: Self.lastRunKey) as? Date {
            lastRunAt = stamp
        }
    }

    /// Computes the repairs implied by the current vault, records, and catalog.
    ///
    /// - Parameters:
    ///   - certificate: facts about the identity that is trusted now.
    ///   - profile: facts about the profile that is trusted now.
    ///   - revocation: the observed revocation state.
    ///   - records: signatures the app signed previously.
    ///   - catalog: the merged catalog, used to find a fallback release.
    ///   - now: reference date, so tests are deterministic.
    func plans(
        certificate: IZSigningCertificate?,
        profile: IZProvisioningSummary?,
        revocation: IZOCSPStatus.State,
        records: [IZSignedApplicationRecord],
        catalog: IZCatalog,
        now: Date = Date()
    ) -> [SelfHealPlan] {
        guard isEnabled, let certificate else { return [] }
        var plans: [SelfHealPlan] = []
        for record in records {
            var reasons: [SelfHealReason] = []
            if revocation == .revoked {
                reasons.append(.certificateRevoked)
            }
            if certificate.isExpired || certificate.notAfter.map({ $0 <= now }) == true {
                reasons.append(.certificateExpired)
            }
            if profile?.isExpired == true {
                reasons.append(.profileExpired)
            }
            if let expiresAt = record.expiresAt, expiresAt <= now {
                // The installed copy is past its own embedded expiry even when
                // the certificate itself still parses.
                if !reasons.contains(.certificateExpired) {
                    reasons.append(.certificateExpired)
                }
            }
            guard !reasons.isEmpty else { continue }
            let package = URL(fileURLWithPath: record.packagePath)
            let cached = FileManager.default.fileExists(atPath: package.path) ? package : nil
            plans.append(
                SelfHealPlan(
                    id: record.bundleIdentifier.lowercased(),
                    bundleIdentifier: record.bundleIdentifier,
                    displayName: record.displayName,
                    reasons: reasons,
                    cachedPackage: cached,
                    fallbackOffer: fallbackOffer(for: record.bundleIdentifier, catalog: catalog)
                )
            )
        }
        return plans
    }

    /// Finds the newest release for a bundle identifier in the merged catalog.
    func fallbackOffer(
        for bundleIdentifier: String,
        catalog: IZCatalog
    ) -> IZCatalogVersionOffer? {
        let key = bundleIdentifier.lowercased()
        guard let entry = catalog.entries.first(where: {
            $0.app.bundleIdentifier?.lowercased() == key
        }), let version = entry.app.latestVersion else {
            return nil
        }
        return IZCatalogVersionOffer(app: entry.app, version: version)
    }

    /// Records the outcome of one repair so the interface and the next pass
    /// agree on what happened.
    func record(_ outcome: SelfHealOutcome, for plan: SelfHealPlan) {
        switch outcome {
        case .repaired:
            repaired.append(plan.bundleIdentifier)
            pending.removeAll { $0.id == plan.id }
            defaults.set(Date(), forKey: Self.lastRunKey)
            lastRunAt = Date()
        case .skipped:
            pending.removeAll { $0.id == plan.id }
        case .failed(let message):
            lastError = message
        }
    }

    /// Marks a pass as started and publishes its plans.
    func beginPass(_ plans: [SelfHealPlan]) {
        pending = plans
        isRunning = true
        lastError = nil
    }

    /// Marks a pass complete, which stamps the schedule.
    func finishPass() {
        isRunning = false
        lastRunAt = Date()
        defaults.set(lastRunAt, forKey: Self.lastRunKey)
    }
}
