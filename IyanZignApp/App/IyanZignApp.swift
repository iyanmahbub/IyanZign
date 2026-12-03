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

    @State private var model = IZAppModel()
    @State private var catalog = IZCatalogModel()
    @State private var credentials = IZCredentialModel()
    @State private var preferences = IZTabPreferences()
    @State private var automation = AutoRenewalCoordinator()
    @AppStorage("IZThemeChoice")
    private var theme = IZThemeChoice.system.rawValue

    private var preferredColorScheme: ColorScheme? {
        (IZThemeChoice(rawValue: theme) ?? .system).colorScheme
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(model)
                .environment(catalog)
                .environment(credentials)
                .environment(preferences)
                .environment(automation)
                .preferredColorScheme(preferredColorScheme)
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
                    guard !Self.isRunningUnitTests else {
                        return
                    }
                    await catalog.loadStarterSources()
                }
        }
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private static var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private func route(_ url: URL) async {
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
