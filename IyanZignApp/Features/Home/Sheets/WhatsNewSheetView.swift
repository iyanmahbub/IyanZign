//
//  WhatsNewSheetView.swift
//  IyanZign
//
//  A version-aware release highlights sheet. It appears once per upgrade and
//  is always reachable from Settings.
//

import SwiftUI

struct IZReleaseHighlight: Identifiable, Sendable {
    let id = UUID()
    let symbol: String
    let title: String
    let detail: String
}

struct WhatsNewSheetView: View {
    @Environment(\.dismiss)
    private var dismiss
    @Environment(AutoRenewalCoordinator.self)
    private var coordinator

    private static let lastSeenKey = "IZLastSeenVersion"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["IyanZignReleaseVersion"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "1.0.0"
    }

    static var shouldPresentOnLaunch: Bool {
        let defaults = UserDefaults.standard
        guard let previous = defaults.string(forKey: lastSeenKey) else {
            defaults.set(currentVersion, forKey: lastSeenKey)
            return false
        }
        return previous != currentVersion
    }

    static func markCurrentVersionSeen() {
        UserDefaults.standard.set(currentVersion, forKey: lastSeenKey)
    }

    private var highlights: [IZReleaseHighlight] {
        [
            IZReleaseHighlight(
                symbol: "arrow.triangle.2.circlepath",
                title: "Release channels",
                detail: "Choose Stable, Beta & RC, Nightly, or Development. The coordinator " +
                    "checks the selected channel and schedules renewals."
            ),
            IZReleaseHighlight(
                symbol: "checkmark.seal",
                title: "Local integrity verification",
                detail: "Hash any IPA, DMG, or ZIP with CryptoKit and compare it against the " +
                    "published SHA256SUMS value before installing."
            ),
            IZReleaseHighlight(
                symbol: "sparkles.rectangle.stack",
                title: "A new app icon family",
                detail: "Light, Dark, Tinted, Clear, and the complete macOS icon set now share " +
                    "one precise geometric mark."
            ),
            IZReleaseHighlight(
                symbol: "globe",
                title: "A richer release portal",
                detail: "Browse the curated catalogs, follow the install wizard, scan " +
                    "subscription QR codes, and verify downloads in your browser."
            ),
            IZReleaseHighlight(
                symbol: "lock.shield",
                title: "Privacy, plainly stated",
                detail: "Zero telemetry. Support bundles contain only an allowlisted diagnostics " +
                    "summary and are exported as a ZIP you control."
            )
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("IyanZign \(Self.currentVersion)")
                            .font(.largeTitle.weight(.bold))
                        Text("\(coordinator.channel.title) channel · Build \(coordinator.currentBuild)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(highlights) { highlight in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: highlight.symbol)
                                .font(.title2)
                                .foregroundStyle(.tint)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(highlight.title)
                                    .font(.headline)
                                Text(highlight.detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("What’s New")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") {
                        Self.markCurrentVersionSeen()
                        dismiss()
                    }
                }
            }
        }
        .onDisappear {
            Self.markCurrentVersionSeen()
        }
    }
}

#Preview {
    WhatsNewSheetView()
        .environment(AutoRenewalCoordinator())
}
