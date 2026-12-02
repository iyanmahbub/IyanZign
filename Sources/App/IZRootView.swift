//
//  IZRootView.swift
//  IyanZign
//
//  Root scene. A split view on the platforms that have room for a sidebar and a
//  tab view where they do not; both read the same routes and the same model.
//

import IyanZignCore
import SwiftUI

struct IZRootView: View {
    @Environment(IZAppModel.self)
    private var model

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
            List(IZRoute.allCases, id: \.self, selection: sidebarSelection) { route in
                Label(route.title, systemImage: route.symbolName)
            }
            .navigationTitle("IyanZign")
        } detail: {
            destination(for: model.route)
        }
        #else
        TabView(selection: routeSelection) {
            ForEach(IZRoute.allCases, id: \.self) { route in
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
        case .library:
            IZLibraryView()
        case .device, .backup, .settings:
            IZSettingsView(route: route)
        }
    }
}

#Preview {
    IZRootView()
        .environment(IZAppModel())
}
