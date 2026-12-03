//
//  AppStoreStyleHeader.swift
//  IyanZign
//
//  The persistent top-right control found on the primary destinations: an
//  update indicator and the account avatar that opens Settings. Both are real
//  buttons with labels, hints, and generous hit targets, and the update
//  indicator never uses colour alone to carry its meaning.
//
//  The avatar is the only navigation control, so it stays reachable at every
//  Dynamic Type size and on every platform: a compact circle on iOS and a
//  labelled control on macOS.
//

import SwiftUI

/// Identifies the artwork the avatar shows for the current account.
struct AvatarAppearance: Equatable, Sendable {
    /// Up to two characters derived from the account name or team.
    let initials: String
    /// Stable hue derived from the account identifier, so the colour does not
    /// change between launches for the same account.
    let hue: Double

    init(displayName: String?, identifier: String?) {
        let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source = trimmed.isEmpty ? (identifier ?? "IyanZign") : trimmed
        let letters = source
            .split(whereSeparator: { $0 == " " || $0 == "." || $0 == "-" || $0 == "_" })
            .prefix(2)
            .compactMap(\.first)
        initials = letters.isEmpty ? "IZ" : String(letters).uppercased()
        // A deterministic hash: sum of unicode scalars keeps the hue stable
        // across launches and processes, which `hashValue` does not guarantee.
        let scalarSum = (identifier ?? source).unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        hue = Double(scalarSum % 360) / 360
    }

    var color: Color {
        Color(hue: hue, saturation: 0.45, brightness: 0.72)
    }
}

/// The update indicator shown left of the avatar.
struct UpdateStatusButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 30, height: 30)
                // `count` is an Int tally, not a collection.
                // swiftlint:disable:next empty_count
                if count > 0 {
                    Text(count > 99 ? "99+" : String(count))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, count > 9 ? 5 : 4)
                        .padding(.vertical, 1)
                        .background(.red, in: Capsule())
                        .offset(x: 6, y: -3)
                }
            }
        }
        .buttonStyle(.plain)
        .izMinimumHitTarget()
        // swiftlint:disable:next empty_count
        .accessibilityLabel(count > 0 ? "Updates available: \(count)" : "Updates")
        .accessibilityHint("Shows installed applications with a newer version")
        .accessibilityIdentifier("updates-indicator")
    }
}

/// The circular account avatar that opens Settings.
struct AccountAvatarButton: View {
    let appearance: AvatarAppearance
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(appearance.color.gradient)
                Text(appearance.initials)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .overlay {
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .izMinimumHitTarget()
        .accessibilityLabel("Settings and account")
        .accessibilityHint("Opens Settings, where the signing identity and account are managed")
        .accessibilityIdentifier("account-avatar")
    }
}

extension View {
    /// Adds the App Store style top-right controls to a navigation bar.
    ///
    /// - Parameters:
    ///   - updateCount: number of pending updates, shown as a badge when positive.
    ///   - avatar: appearance of the account avatar.
    ///   - accountName: display name used to build the avatar when `avatar` is nil.
    ///   - onUpdates: invoked when the update indicator is tapped.
    ///   - onAccount: invoked when the avatar is tapped.
    func appStoreHeader(
        updateCount: Int,
        avatar: AvatarAppearance?,
        accountName: String?,
        onUpdates: @escaping () -> Void,
        onAccount: @escaping () -> Void
    ) -> some View {
        toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                UpdateStatusButton(count: updateCount, action: onUpdates)
                AccountAvatarButton(
                    appearance: avatar ?? AvatarAppearance(displayName: accountName, identifier: accountName),
                    action: onAccount
                )
            }
        }
    }
}

#Preview("Header controls") {
    HStack(spacing: 16) {
        UpdateStatusButton(count: 3) {}
        AccountAvatarButton(appearance: AvatarAppearance(displayName: "Iyan Zign", identifier: "team")) {}
    }
    .padding()
}
