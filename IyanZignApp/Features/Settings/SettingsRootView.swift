//
//  IZSettingsHubView.swift
//  IyanZign
//
//  Settings is the hub for everything that is not a catalog destination. The
//  ten domains each own a folder; the hub only composes their entry points so
//  there is one implementation per topic.
//

import SwiftUI

struct IZSettingsHubView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZTabPreferences.self)
    private var preferences
    @Environment(AutoRenewalCoordinator.self)
    private var automation

    @State private var isShowingWhatsNew = false
    @State private var isShowingLegal = false

    var body: some View {
        Form {
            Section("Appearance") {
                NavigationLink {
                    ThemeAndIconPickerView()
                } label: {
                    SettingsTileLabel(
                        title: "Theme & icon",
                        systemImage: "paintbrush",
                        tint: SettingsTileLabel.Tint.appearance
                    )
                }
                NavigationLink {
                    LanguageAndAccessibilityView()
                } label: {
                    SettingsTileLabel(
                        title: "Language & accessibility",
                        systemImage: "accessibility",
                        tint: SettingsTileLabel.Tint.appearance
                    )
                }
                Picker(
                    "Default launch tab",
                    selection: Binding(
                        get: { preferences.launchRoute },
                        set: { preferences.launchRoute = $0 }
                    )
                ) {
                    ForEach(IZRoute.tabs) { route in
                        Label(route.title, systemImage: route.symbolName).tag(route)
                    }
                }
                NavigationLink {
                    IZTabBarEditorView()
                } label: {
                    SettingsTileLabel(
                        title: "Tabs",
                        systemImage: "rectangle.split.3x1",
                        tint: SettingsTileLabel.Tint.appearance
                    )
                }
            }
            Section("Device") {
                NavigationLink {
                    DeviceLinkSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Device link & just-in-time",
                        systemImage: "cable.connector",
                        tint: SettingsTileLabel.Tint.device
                    )
                }
                LabeledContent("Tunnel", value: model.tunnelActive ? "Active" : "Stopped")
            }
            Section("Updates") {
                NavigationLink {
                    UpdatesManagementView()
                        .environment(model)
                        .environment(catalog)
                        .environment(automation)
                        .environment(automation.updatePreferences)
                } label: {
                    SettingsTileLabel(
                        title: "Updates",
                        systemImage: "arrow.down.circle",
                        tint: SettingsTileLabel.Tint.updates
                    )
                }
                LabeledContent(
                    "Pending",
                    value: "\(model.availableUpdates(in: catalog.catalog).count)"
                )
                .font(.body.monospacedDigit())
                LabeledContent(
                    "Next renewal",
                    value: automation.nextRenewalDate?.formatted(date: .abbreviated, time: .omitted)
                        ?? "Not scheduled"
                )
            }
            Section("Notifications") {
                NavigationLink {
                    NotificationSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Notifications",
                        systemImage: "bell.badge",
                        tint: SettingsTileLabel.Tint.notifications
                    )
                }
            }
            Section("Data") {
                NavigationLink {
                    BackupSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Encrypted backup",
                        systemImage: "lock.doc",
                        tint: SettingsTileLabel.Tint.data
                    )
                }
                NavigationLink {
                    HiddenSourcesRefreshView()
                } label: {
                    SettingsTileLabel(
                        title: "Hidden sources",
                        systemImage: "eye.slash",
                        tint: SettingsTileLabel.Tint.data
                    )
                }
                LabeledContent("Catalog sources", value: "\(catalog.sources.count)")
            }
            Section("Catalog") {
                NavigationLink {
                    CatalogSourcesSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Catalog & sources",
                        systemImage: "square.stack.3d.down.right",
                        tint: SettingsTileLabel.Tint.catalog
                    )
                }
                LabeledContent("Applications", value: "\(catalog.catalog.entries.count)")
            }
            Section("Release & Automation") {
                NavigationLink {
                    ReleaseChannelSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Release channel & renewal",
                        systemImage: "arrow.triangle.2.circlepath",
                        tint: SettingsTileLabel.Tint.release
                    )
                }
                LabeledContent("Channel", value: automation.channel.title)
                LabeledContent("Version", value: automation.currentVersion)
            }
            Section("Signing") {
                CertificateHealthCard(
                    snapshot: .make(
                        certificate: credentials.certificate,
                        profile: credentials.profile,
                        revocation: credentials.revocationState
                    ),
                    compact: true
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                NavigationLink {
                    SelfHealingSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Self-heal",
                        subtitle: "Repair revoked or expired signatures",
                        systemImage: "wrench.and.screwdriver",
                        tint: SettingsTileLabel.Tint.signing
                    )
                }
                NavigationLink {
                    CertificateHealthView()
                } label: {
                    SettingsTileLabel(
                        title: "Certificate health",
                        systemImage: "heart.text.square",
                        tint: SettingsTileLabel.Tint.signing
                    )
                }
                NavigationLink {
                    SigningSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Certificate pass",
                        systemImage: "checkmark.seal",
                        tint: SettingsTileLabel.Tint.signing
                    )
                }
                NavigationLink {
                    EntitlementsAndPlistRulesView()
                } label: {
                    SettingsTileLabel(
                        title: "Entitlements & Info.plist",
                        systemImage: "checklist",
                        tint: SettingsTileLabel.Tint.signing
                    )
                }
                NavigationLink {
                    AnisetteFailoverSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Provisioning failover",
                        systemImage: "arrow.triangle.branch",
                        tint: SettingsTileLabel.Tint.signing
                    )
                }
                LabeledContent(
                    "Certificate",
                    value: credentials.certificate?.statusLabel ?? "None stored"
                )
            }
            Section("Security & Privacy") {
                NavigationLink {
                    BiometricVaultLockView()
                } label: {
                    SettingsTileLabel(
                        title: "Vault lock",
                        systemImage: "faceid",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
                NavigationLink {
                    SecurityPrivacySettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Security & privacy",
                        systemImage: "lock.shield",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
                Button {
                    isShowingLegal = true
                } label: {
                    SettingsTileLabel(
                        title: "Legal & Privacy",
                        systemImage: "checkmark.shield",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
            }
            Section("Support") {
                NavigationLink {
                    SupportDiagnosticsView()
                } label: {
                    SettingsTileLabel(
                        title: "Support & diagnostics",
                        systemImage: "stethoscope",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
            }
            Section("Advanced") {
                NavigationLink {
                    AdvancedSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "Advanced",
                        systemImage: "slider.horizontal.3",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
            }
            Section("About") {
                NavigationLink {
                    AboutSettingsView()
                } label: {
                    SettingsTileLabel(
                        title: "About IyanZign",
                        systemImage: "info.circle",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
                Button {
                    isShowingWhatsNew = true
                } label: {
                    SettingsTileLabel(
                        title: "What’s New",
                        systemImage: "sparkles",
                        tint: SettingsTileLabel.Tint.about
                    )
                }
                LabeledContent("License", value: "GNU GPL-3.0")
            }
            Section("Status") {
                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .sheet(isPresented: $isShowingWhatsNew) {
            WhatsNewSheetView()
                .environment(automation)
        }
        .sheet(isPresented: $isShowingLegal) {
            LegalAndPrivacySheet()
                .environment(automation)
                .environment(catalog)
        }
    }
}

#Preview {
    NavigationStack {
        IZSettingsHubView()
            .environment(IZAppModel())
            .environment(IZCatalogModel())
            .environment(IZCredentialModel())
            .environment(IZTabPreferences())
            .environment(AutoRenewalCoordinator())
            .environment(IZUpdatePreferences.shared)
    }
}

/// Named entry point used by previews and navigation hosts that refer to the
/// Settings root by its file name.
struct SettingsRootView: View {
    var body: some View {
        IZSettingsHubView()
    }
}
