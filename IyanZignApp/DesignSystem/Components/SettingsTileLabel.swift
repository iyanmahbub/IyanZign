//
//  SettingsTileLabel.swift
//  IyanZign
//
//  Settings rows use a coloured, rounded SF Symbol tile followed by a title and
//  an optional subtitle. The tile is decorative, so the accessibility label is
//  built from the text alone; the colour is never the only signal.
//

import SwiftUI

struct SettingsTileLabel: View {
    let title: String
    var subtitle: String?
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(subtitle.map { "\(title). \($0)" } ?? title)
    }
}

extension SettingsTileLabel {
    /// Tints used across the settings hub, matched to the domain rather than
    /// chosen per row, so the same topic always reads the same colour.
    enum Tint {
        static let appearance = Color.blue
        static let device = Color.teal
        static let updates = Color.green
        static let notifications = Color.orange
        static let data = Color.indigo
        static let catalog = Color.purple
        static let release = Color.pink
        static let signing = Color.red
        static let about = Color.gray
    }
}

#Preview("Settings tiles") {
    Form {
        SettingsTileLabel(title: "Theme & icon", systemImage: "paintbrush", tint: SettingsTileLabel.Tint.appearance)
        SettingsTileLabel(
            title: "Updates",
            subtitle: "Two pending",
            systemImage: "arrow.down.circle",
            tint: SettingsTileLabel.Tint.updates
        )
    }
}
