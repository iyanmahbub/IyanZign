//
//  IyanZignApp.swift
//  IyanZign
//
//  Application entry point. The scene owns one model, routes every deep link
//  through a single parser, and hands the backing services to the views.
//

import Foundation
import SwiftUI

@main
struct IyanZignApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(IZQuickActionAppDelegate.self)
    private var appDelegate
    #endif

    @State private var model: IZAppModel?
    @State private var catalog: IZCatalogModel?
    @State private var credentials: IZCredentialModel?
    @State private var preferences: IZTabPreferences?
    @State private var automation: AutoRenewalCoordinator?
    @State private var healing: SelfHealingService?
    @AppStorage("IZThemeChoice")
    private var theme = IZThemeChoice.system.rawValue
    @AppStorage("IZLanguage")
    private var language = "system"

    private var preferredColorScheme: ColorScheme? {
        (IZThemeChoice(rawValue: theme) ?? .system).colorScheme
    }

    private var locale: Locale {
        language == "system" ? .autoupdatingCurrent : Locale(identifier: language)
    }

    private var layoutDirection: LayoutDirection {
        return Locale.characterDirection(forLanguage: locale.identifier) == .rightToLeft
            ? .rightToLeft
            : .leftToRight
    }

    init() {
        guard !Self.isRunningUnitTests else {
            return
        }
        _model = State(initialValue: IZAppModel())
        _catalog = State(initialValue: IZCatalogModel())
        _credentials = State(initialValue: IZCredentialModel())
        _preferences = State(initialValue: IZTabPreferences())
        _automation = State(initialValue: AutoRenewalCoordinator())
        _healing = State(initialValue: SelfHealingService())
    }

    var body: some Scene {
        WindowGroup {
            if let model, let catalog, let credentials, let preferences, let automation, let healing {
                RootTabView()
                    .environment(model)
                    .environment(catalog)
                    .environment(credentials)
                    .environment(preferences)
                    .environment(automation)
                    .environment(automation.updatePreferences)
                    .environment(healing)
                    .environment(healing.coordinator)
                    .preferredColorScheme(preferredColorScheme)
                    .environment(\.locale, locale)
                    .environment(\.layoutDirection, layoutDirection)
                    .izThemedRoot()
                    .onOpenURL { url in
                        model.open(url)
                        Task {
                            await route(url)
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .izQuickAction)) { note in
                        guard let raw = note.object as? String else {
                            return
                        }
                        model.quickAction = IZQuickAction(rawValue: raw)
                    }
                    .task {
                        await catalog.loadStarterSources()
                    }
                    .onChange(of: catalog.catalog) { _, merged in
                        model.adopt(merged)
                    }
                    .onAppear {
                        // Adopt whatever the catalog model already holds so the
                        // first healing pass sees entries without waiting for a
                        // refresh.
                        model.adopt(catalog.catalog)
                    }
                    .task {
                        // One healing pass per launch. The pass only enqueues the
                        // repairs the vault and the records already justify.
                        await healing.heal(credentials: credentials, host: model)
                    }
            } else {
                Text("Running unit tests")
            }
        }
    }

    private static var isRunningUnitTests: Bool {
        guard !ProcessInfo.processInfo.arguments.contains("--ui-testing") else {
            return false
        }
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private func route(_ url: URL) async {
        guard let model, let credentials, let catalog else {
            return
        }
        if let link = IZDeepLink(url: url) {
            switch link.action {
            case .install(let remote):
                await model.downloadDirectPackage(remote)
            case .importCertificate(let p12, let provision, let password):
                await credentials.importCertificate(
                    from: p12,
                    provisionURL: provision,
                    password: password
                )
            case .addSource, .show:
                break
            }
        }
        await catalog.handle(url)
    }
}
