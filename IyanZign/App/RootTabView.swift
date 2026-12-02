//
//  RootTabView.swift
//  IyanZign
//
//  Root scene. A tab view where the tabs are the four catalog destinations, and
//  a split view on the platforms that have room for a sidebar. Both read the
//  same routes and the same models, so a link, a tab, and a sidebar row select
//  the very same screen.
//

import SwiftUI

struct RootTabView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog

    private var routeSelection: Binding<IZRoute> {
        Binding(
            get: { model.route },
            set: { model.route = $0 }
        )
    }

    /// Sidebar selection is optional because a split view can have no row
    /// selected, while a tab view always has one.
    private var sidebarSelection: Binding<IZRoute?> {
        Binding(
            get: { model.route },
            set: { route in
                if let route {
                    model.route = route
                }
            }
        )
    }

    var body: some View {
        #if os(macOS)
        NavigationSplitView {
            List(IZRoute.tabs, id: \.self, selection: sidebarSelection) { route in
                Label(route.title, systemImage: route.symbolName)
            }
            .navigationTitle("IyanZign")
        } detail: {
            NavigationStack {
                destination(for: model.route)
            }
        }
        #else
        TabView(selection: routeSelection) {
            ForEach(IZRoute.tabs) { route in
                NavigationStack {
                    destination(for: route)
                }
                .tabItem {
                    Label(route.title, systemImage: route.symbolName)
                }
                .tag(route)
            }
        }
        #endif
    }

    @ViewBuilder
    private func destination(for route: IZRoute) -> some View {
        switch route {
        case .discover:
            IZDiscoverView()
        case .sources:
            IZSourcesView()
        case .library:
            IZLibraryView()
        case .settings:
            IZSettingsHubView()
        case .device:
            IZSettingsView(route: .device)
        case .backup:
            IZSettingsView(route: .backup)
        }
    }
}

#Preview {
    RootTabView()
        .environment(IZAppModel())
        .environment(IZCatalogModel())
}
