//
//  IyanZignApp.swift
//  IyanZign
//
//  Application entry point. The scene owns one model, routes every deep link
//  through a single parser, and hands the backing services to the views.
//

import SwiftUI

@main
struct IyanZignApp: App {
    @State private var model = IZAppModel()
    @State private var catalog = IZCatalogModel()
    @State private var credentials = IZCredentialModel()
    @State private var preferences = IZTabPreferences()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(model)
                .environment(catalog)
                .environment(credentials)
                .environment(preferences)
                .onOpenURL { url in
                    model.open(url)
                    Task {
                        await catalog.handle(url)
                    }
                }
                .task {
                    await catalog.loadStarterSources()
                }
        }
    }
}
