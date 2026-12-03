//
//  DownloadProgressPill.swift
//  IyanZign
//
//  A floating summary of the load the app is carrying: queued, downloading,
//  and signing work. It appears on every destination, collapses when idle, and
//  expands to the Library, where the full tray lives. The ring animates only
//  when motion is allowed.
//

import SwiftUI

struct DownloadProgressPill: View {
    /// Operations that are queued, downloading, or signing.
    let activeCount: Int
    /// Aggregate progress across the active operations, zero through one.
    let progress: Double
    /// Number of operations waiting for a signing identity.
    let signingCount: Int
    let openLibrary: () -> Void

    private var summary: String {
        if signingCount > 0 {
            return signingCount == 1 ? "Signing 1 app" : "Signing \(signingCount) apps"
        }
        if activeCount == 1 {
            return "1 download"
        }
        return "\(activeCount) downloads"
    }

    var body: some View {
        if activeCount > 0 || signingCount > 0 {
            Button(action: openLibrary) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .stroke(.white.opacity(0.25), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: min(max(progress, 0), 1))
                            .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: signingCount > 0 ? "signature" : "arrow.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 22, height: 22)
                    Text(summary)
                        .font(.footnote.weight(.semibold))
                    Text("\(Int((min(max(progress, 0), 1)) * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.black.opacity(0.72), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                }
            }
            .buttonStyle(.plain)
            .izAnimation(.snappy(duration: 0.3), value: progress)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(summary), \(Int(min(max(progress, 0), 1) * 100)) percent complete")
            .accessibilityHint("Opens the Library, where each operation can be cancelled")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("download-progress-pill")
        }
    }
}
