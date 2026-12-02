//
//  ExpiringAppsRibbonView.swift
//  IyanZign
//
//  A 48-hour renewal ribbon. Every record points back to the package it was
//  signed from, so renewing is a single action instead of a hunt through Files.
//

import SwiftUI

struct ExpiringAppsRibbonView: View {
    let records: [IZSignedApplicationRecord]
    let renewAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Expiring within 48 hours", systemImage: "clock.badge.exclamationmark")
                    .font(.headline)
                Spacer(minLength: 8)
                Button("Renew All", action: renewAll)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(records.isEmpty)
            }
            if records.isEmpty {
                Text("Nothing needs renewal in this window.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(records) { record in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(record.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(record.bundleIdentifier)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if let expiresAt = record.expiresAt {
                                    Text(expiresAt, style: .relative)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(record.isExpired ? .red : .orange)
                                }
                            }
                            .padding(12)
                            .frame(width: 178, alignment: .leading)
                            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
