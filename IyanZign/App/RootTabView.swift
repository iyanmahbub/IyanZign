//
//  RootTabView.swift
//  IyanZign
//
//  Root scene. The bar renders whichever destinations the user kept and in the
//  order they chose; the split view on the platforms with room for a sidebar uses
//  the same list. A link, a tab, and a sidebar row select the same screen.
//

import SwiftUI

struct RootTabView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZCredentialModel.self)
    private var credentials
    @Environment(IZTabPreferences.self)
    private var preferences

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
        shell
            .onChange(of: preferences.visibleRoutes) { _, routes in
                if !routes.contains(model.route), let first = routes.first {
                    model.route = first
                }
            }
    }

    @ViewBuilder
    private var shell: some View {
        #if os(macOS)
        NavigationSplitView {
            List(preferences.visibleRoutes, id: \.self, selection: sidebarSelection) { route in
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
            ForEach(preferences.visibleRoutes) { route in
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
        case .certificates:
            IZCertificatesView()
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
        .environment(IZCredentialModel())
        .environment(IZTabPreferences())
}
