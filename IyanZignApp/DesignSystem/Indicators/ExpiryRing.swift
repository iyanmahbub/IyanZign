//
//  ExpiryRing.swift
//  IyanZign
//
//  A small, dependency-free ring that communicates remaining validity as a
//  fraction of a window. It renders at any Dynamic Type size, hides itself from
//  assistive technologies, and leaves the label to the caller, so the same
//  control serves certificate health, profile health, and quota pressure.
//

import SwiftUI

struct ExpiryRing: View {
    /// Fraction of the window that remains, clamped to zero through one.
    let fraction: Double
    /// Colour for the filled arc.
    let tint: Color
    /// Outer diameter in points.
    var diameter: CGFloat = 28
    /// Arc width in points.
    var lineWidth: CGFloat = 3.5
    /// Optional symbol rendered inside the ring.
    var symbol: String?

    private var clamped: Double {
        min(max(fraction, 0), 1)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    tint,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: diameter * 0.38, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true) // the neighbouring label is the accessible value
    }
}

#Preview("Expiry ring states") {
    HStack(spacing: 20) {
        ExpiryRing(fraction: 1, tint: .green, symbol: "checkmark")
        ExpiryRing(fraction: 0.35, tint: .orange, symbol: "clock")
        ExpiryRing(fraction: 0, tint: .red, symbol: "xmark")
    }
    .padding()
}
