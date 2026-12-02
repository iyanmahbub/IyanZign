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

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(model)
                .environment(catalog)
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
