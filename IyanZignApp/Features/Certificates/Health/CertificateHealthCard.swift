//
//  CertificateHealthCard.swift
//  IyanZign
//
//  The certificate health summary. Every ring carries its own label and value,
//  so the card reads correctly with VoiceOver and at every Dynamic Type size
//  without relying on colour alone.
//

import SwiftUI
import IyanZignCore

struct CertificateHealthCard: View {
    let snapshot: CertificateHealthSnapshot
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack(spacing: 10) {
                Image(systemName: snapshot.state.symbol)
                    .font(.headline)
                    .foregroundStyle(snapshot.state.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.headline)
                        .font(.headline)
                    Text(snapshot.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Certificate health: \(snapshot.headline). \(snapshot.detail)")

            if !snapshot.rings.isEmpty {
                HStack(spacing: compact ? 14 : 22) {
                    ForEach(snapshot.rings) { ring in
                        ringView(ring)
                    }
                }
            }
        }
        .padding(compact ? 10 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func ringView(_ ring: CertificateHealthRing) -> some View {
        HStack(spacing: 8) {
            ExpiryRing(
                fraction: ring.fraction,
                tint: bandTint(ring),
                diameter: compact ? 24 : 30,
                symbol: ring.daysRemaining.flatMap { $0 < 0 ? "xmark" : nil }
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(ring.title)
                    .font(.caption.weight(.medium))
                Text(ring.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ring.title): \(ring.detail)")
        .accessibilityValue(ringValue(ring))
    }

    private func bandTint(_ ring: CertificateHealthRing) -> Color {
        guard let days = ring.daysRemaining else { return .secondary }
        if days < 0 { return .red }
        if days <= 7 { return .orange }
        return .green
    }

    private func ringValue(_ ring: CertificateHealthRing) -> String {
        guard let days = ring.daysRemaining else { return "window unknown" }
        return days < 0 ? "expired \(abs(days)) days ago" : "\(days) days remaining"
    }
}

#Preview("Health card") {
    let certificate = IZSigningCertificate(
        id: "1",
        commonName: "Example Team",
        teamIdentifier: nil,
        serialNumber: "1",
        notBefore: Date().addingTimeInterval(-86_400 * 300),
        notAfter: Date().addingTimeInterval(86_400 * 60),
        isExpired: false,
        daysRemaining: 60
    )
    CertificateHealthCard(
        snapshot: .make(certificate: certificate, profile: nil, revocation: .good)
    )
    .padding()
}
