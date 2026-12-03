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
                    Label("Theme & icon", systemImage: "paintbrush")
                }
                NavigationLink {
                    LanguageAndAccessibilityView()
                } label: {
                    Label("Language & accessibility", systemImage: "accessibility")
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
                    Label("Tabs", systemImage: "rectangle.split.3x1")
                }
            }
            Section("Device") {
                NavigationLink {
                    DeviceLinkSettingsView()
                } label: {
                    Label("Device link & just-in-time", systemImage: "cable.connector")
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
                    Label("Updates", systemImage: "arrow.down.circle")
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
                    Label("Notifications", systemImage: "bell.badge")
                }
            }
            Section("Data") {
                NavigationLink {
                    BackupSettingsView()
                } label: {
                    Label("Encrypted backup", systemImage: "lock.doc")
                }
                NavigationLink {
                    HiddenSourcesRefreshView()
                } label: {
                    Label("Hidden sources", systemImage: "eye.slash")
                }
                LabeledContent("Catalog sources", value: "\(catalog.sources.count)")
            }
            Section("Catalog") {
                NavigationLink {
                    CatalogSourcesSettingsView()
                } label: {
                    Label("Catalog & sources", systemImage: "square.stack.3d.down.right")
                }
                LabeledContent("Applications", value: "\(catalog.catalog.entries.count)")
            }
            Section("Release & Automation") {
                NavigationLink {
                    ReleaseChannelSettingsView()
                } label: {
                    Label("Release channel & renewal", systemImage: "arrow.triangle.2.circlepath")
                }
                LabeledContent("Channel", value: automation.channel.title)
                LabeledContent("Version", value: automation.currentVersion)
            }
            Section("Signing") {
                NavigationLink {
                    SigningSettingsView()
                } label: {
                    Label("Certificate pass", systemImage: "checkmark.seal")
                }
                NavigationLink {
                    EntitlementsAndPlistRulesView()
                } label: {
                    Label("Entitlements & Info.plist", systemImage: "checklist")
                }
                NavigationLink {
                    AnisetteFailoverSettingsView()
                } label: {
                    Label("Provisioning failover", systemImage: "arrow.triangle.branch")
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
                    Label("Vault lock", systemImage: "faceid")
                }
                NavigationLink {
                    SecurityPrivacySettingsView()
                } label: {
                    Label("Security & privacy", systemImage: "lock.shield")
                }
                Button {
                    isShowingLegal = true
                } label: {
                    Label("Legal & Privacy", systemImage: "checkmark.shield")
                }
            }
            Section("Support") {
                NavigationLink {
                    SupportDiagnosticsView()
                } label: {
                    Label("Support & diagnostics", systemImage: "stethoscope")
                }
            }
            Section("Advanced") {
                NavigationLink {
                    AdvancedSettingsView()
                } label: {
                    Label("Advanced", systemImage: "slider.horizontal.3")
                }
            }
            Section("About") {
                NavigationLink {
                    AboutSettingsView()
                } label: {
                    Label("About IyanZign", systemImage: "info.circle")
                }
                Button {
                    isShowingWhatsNew = true
                } label: {
                    Label("What’s New", systemImage: "sparkles")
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
