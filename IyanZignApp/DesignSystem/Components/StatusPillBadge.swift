//
//  StatusPillBadge.swift
//  IyanZign
//
//  Compact status label used across the dashboard, catalogs, and Settings.
//

import SwiftUI

struct StatusPillBadge: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = IZDesign.accent

    var body: some View {
        Label {
            Text(title)
        } icon: {
            if let systemImage {
                Image(systemName: systemImage)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.5)
        }
    }
}

#Preview {
    HStack {
        StatusPillBadge(title: "Signed", systemImage: "checkmark.seal.fill", tint: .green)
        StatusPillBadge(title: "Beta", systemImage: "flask.fill", tint: .orange)
    }
    .padding()
}
