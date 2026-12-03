//
//  RootTabView.swift
//  IyanZign
//
//  Root scene. Home is the launch destination, the five customizable tabs stay
//  one tap away, Settings opens from the toolbar, and a floating search field
//  reaches across every visible catalog and the library.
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
    @Environment(AutoRenewalCoordinator.self)
    private var automation

    @State private var isShowingSettings = false
    @State private var isShowingSearch = false
    @State private var isShowingWelcome = !UserDefaults.standard.bool(forKey: "IZOnboardingComplete")
    @State private var isShowingWhatsNew = WhatsNewSheetView.shouldPresentOnLaunch

    private var routeSelection: Binding<IZRoute> {
        Binding(
            get: { model.route },
            set: { model.route = $0 }
        )
    }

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
            .onChange(of: model.route) { _, route in
                if route == .settings {
                    isShowingSettings = true
                    if !preferences.visibleRoutes.contains(route) {
                        model.route = .home
                    }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                NavigationStack {
                    IZSettingsHubView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    isShowingSettings = false
                                }
                            }
                        }
                }
                .environment(model)
                .environment(catalog)
                .environment(credentials)
                .environment(preferences)
                .environment(automation)
            }
            .sheet(isPresented: $isShowingWhatsNew) {
                WhatsNewSheetView()
                    .environment(automation)
            }
            .sheet(isPresented: $isShowingSearch) {
                UnifiedGlobalSearchSheet()
                    .environment(model)
                    .environment(catalog)
            }
            .sheet(isPresented: $isShowingWelcome) {
                WelcomeOnboardingSheet()
                    .environment(catalog)
            }
    }

    @ViewBuilder private var shell: some View {
        #if os(macOS)
        NavigationSplitView {
            List(preferences.visibleRoutes + [.settings], id: \.self, selection: sidebarSelection) { route in
                Label(route.title, systemImage: route.symbolName)
            }
            .navigationTitle("IyanZign")
        } detail: {
            NavigationStack {
                destination(for: model.route)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            searchButton
                        }
                    }
            }
        }
        #else
        TabView(selection: routeSelection) {
            ForEach(preferences.visibleRoutes) { route in
                NavigationStack {
                    destination(for: route)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    isShowingSettings = true
                                } label: {
                                    Image(systemName: "gearshape")
                                }
                                .accessibilityLabel("Settings")
                            }
                        }
                }
                .tabItem {
                    Label(route.title, systemImage: route.symbolName)
                }
                .tag(route)
            }
        }
        .overlay(alignment: .bottom) {
            Button {
                isShowingSearch = true
            } label: {
                Label("Search All", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 58)
            .accessibilityIdentifier("floating-search")
        }
        #endif
    }

    private var searchButton: some View {
        Button {
            isShowingSearch = true
        } label: {
            Label("Search All", systemImage: "magnifyingglass")
        }
    }

    @ViewBuilder
    private func destination(for route: IZRoute) -> some View {
        switch route {
        case .home:
            HomeCommandCenterView()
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
        .environment(AutoRenewalCoordinator())
}
