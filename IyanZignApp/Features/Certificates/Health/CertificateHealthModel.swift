//
//  CertificateHealthModel.swift
//  IyanZign
//
//  Derives one health verdict from every signal the credential vault already
//  holds: certificate expiry, revocation state, and provisioning-profile
//  expiry. The model is a pure value type, so the ring, the settings tile, and
//  the tests all agree on the same numbers.
//

import Foundation
import IyanZignCore
import SwiftUI

/// The four states a signing setup can be in.
enum CertificateHealth: String, Sendable, CaseIterable {
    /// Everything is present and inside its validity window.
    case healthy
    /// Present, but expiring soon or not yet checked.
    case warning
    /// Expired or revoked.
    case critical
    /// Nothing is stored.
    case missing

    /// Colour used by the ring and the tile.
    var tint: Color {
        switch self {
        case .healthy: .green
        case .warning: .orange
        case .critical: .red
        case .missing: .secondary
        }
    }

    /// Symbol shown inside the ring.
    var symbol: String {
        switch self {
        case .healthy: "checkmark"
        case .warning: "clock"
        case .critical: "xmark"
        case .missing: "circle.dashed"
        }
    }
}

/// Context colours an expiry ring uses for each validity window.
struct ExpiryBand {
    /// Days at or below which the band turns to the warning tint.
    let warningDays: Int

    /// Colour for a remaining-days value.
    func tint(daysRemaining: Int?) -> Color {
        guard let daysRemaining else { return .secondary }
        if daysRemaining < 0 { return .red }
        if daysRemaining <= warningDays { return .orange }
        return .green
    }
}

/// A single ring on the certificate health card.
struct CertificateHealthRing: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let detail: String
    /// Remaining fraction of the validity window, zero through one.
    let fraction: Double
    /// Days left before expiry, negative once expired.
    let daysRemaining: Int?
}

/// Everything the health card and the settings tile need.
struct CertificateHealthSnapshot: Sendable, Equatable {
    let state: CertificateHealth
    let headline: String
    let detail: String
    let rings: [CertificateHealthRing]

    /// Derives a snapshot from the vault's published facts.
    ///
    /// - Parameters:
    ///   - certificate: facts about the signing certificate.
    ///   - profile: facts about the stored provisioning profile.
    ///   - revocation: the observed revocation state.
    ///   - now: the reference date, so tests are deterministic.
    static func make(
        certificate: IZSigningCertificate?,
        profile: IZProvisioningSummary?,
        revocation: IZOCSPStatus.State,
        now: Date = Date()
    ) -> CertificateHealthSnapshot {
        guard let certificate else {
            return CertificateHealthSnapshot(
                state: .missing,
                headline: "No signing identity",
                detail: "Import a certificate and profile, or sign in with a Free Apple ID.",
                rings: []
            )
        }

        let certificateFraction = fraction(
            from: certificate.notBefore,
            to: certificate.notAfter,
            now: now
        )
        var rings: [CertificateHealthRing] = [
            CertificateHealthRing(
                id: "certificate",
                title: "Certificate",
                detail: certificate.statusLabel,
                fraction: certificateFraction,
                daysRemaining: certificate.daysRemaining
            )
        ]

        if let profile {
            rings.append(
                CertificateHealthRing(
                    id: "profile",
                    title: "Profile",
                    detail: profile.statusLabel,
                    fraction: fraction(from: nil, to: profile.expirationDate, now: now),
                    daysRemaining: profile.daysRemaining
                )
            )
        }

        let verdict = verdict(
            for: certificate,
            profile: profile,
            revocation: revocation
        )

        return CertificateHealthSnapshot(
            state: verdict.state,
            headline: verdict.headline,
            detail: certificate.commonName,
            rings: rings
        )
    }

    /// Classify the identity and its profile into one state and one headline.
    ///
    /// Revocation outranks expiry because a revoked identity cannot be renewed
    /// back into service; an unverified identity is reported as a warning
    /// rather than a healthy result so the caller never overstates its state.
    private static func verdict(
        for certificate: IZSigningCertificate,
        profile: IZProvisioningSummary?,
        revocation: IZOCSPStatus.State
    ) -> (state: CertificateHealth, headline: String) {
        switch revocation {
        case .revoked:
            return (.critical, "Revoked")
        case .unknown:
            return (.warning, "Revocation not verified")
        case .good, .unchecked:
            if certificate.isExpired || profile?.isExpired == true {
                return (.critical, "Expired")
            }
            if certificate.expiresSoon || profile?.expiresSoon == true {
                return (.warning, "Expiring soon")
            }
            if revocation == .unchecked {
                return (.warning, "Not verified yet")
            }
            return (.healthy, "Healthy")
        }
    }

    /// Remaining fraction of a validity window, clamped to zero through one.
    ///
    /// A missing lower bound is treated as a full window ending at `to`, which
    /// is the only reading a profile with an expiry and no start supports.
    static func fraction(from start: Date?, to end: Date?, now: Date) -> Double {
        guard let end else { return 0 }
        guard let start else {
            return end > now ? 1 : 0
        }
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        let remaining = end.timeIntervalSince(now)
        return min(max(remaining / total, 0), 1)
    }
}
