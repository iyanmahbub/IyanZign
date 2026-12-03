//
//  RootTabView.swift
//  IyanZign
//
//  Root scene. The same five destinations appear on every device, in one order.
//  Compact platforms use a native tab bar; macOS uses a three-column split view
//  with menu-equivalent keyboard shortcuts. A floating search control sits above
//  the content and expands into an isolated modal search layer.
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

    @State private var isShowingSearch = false
    @State private var isShowingWelcome = !UserDefaults.standard.bool(forKey: "IZOnboardingComplete")
    @State private var isShowingWhatsNew = WhatsNewSheetView.shouldPresentOnLaunch
    @State private var hasAppliedLaunchDestination = false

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

    private var pendingUpdateCount: Int {
        model.availableUpdates(in: catalog.catalog).count
    }

    private var transferPill: some View {
        let summary = model.transferSummary
        return DownloadProgressPill(
            activeCount: summary.active,
            progress: summary.progress,
            signingCount: summary.signing,
            openLibrary: { model.route = .library }
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            shell
            if isShowingSearch {
                FloatingUnifiedSearchOverlay(isPresented: $isShowingSearch)
                    .environment(model)
                    .environment(catalog)
                    .environment(credentials)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(100)
            } else {
                ZStack(alignment: .bottom) {
                    VStack {
                        floatingSearchButton
                        Spacer(minLength: 0)
                    }
                    transferPill
                        .padding(.bottom, 12)
                }
                .zIndex(10)
            }
        }
        .animation(.snappy(duration: 0.24), value: isShowingSearch)
        .background(shortcutButtons)
        .modifier(SearchExitCommand(isPresented: $isShowingSearch))
        .onAppear {
            guard !hasAppliedLaunchDestination else {
                return
            }
            hasAppliedLaunchDestination = true
            if IZRoute.tabs.contains(preferences.launchRoute) {
                model.route = preferences.launchRoute
            }
        }
        .onChange(of: model.route) { _, route in
            // Every deep link resolves to a screen the bar can show; a link that
            // names a settings detail selects Settings, which hosts that detail.
            switch route {
            case .device, .backup:
                model.route = .settings
            case .discover, .home, .library, .certificates, .settings, .sources:
                break
            }
        }
        .sheet(isPresented: $isShowingWhatsNew) {
            WhatsNewSheetView()
                .environment(automation)
        }
        .sheet(isPresented: $isShowingWelcome) {
            WelcomeOnboardingSheet()
                .environment(catalog)
        }
    }

    private var floatingSearchButton: some View {
        Button {
            withAnimation(.snappy(duration: 0.24)) {
                isShowingSearch = true
            }
        } label: {
            Label("Search All", systemImage: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
        .keyboardShortcut("f", modifiers: .command)
        .accessibilityIdentifier("floating-search")
        .accessibilityHint("Search applications, sources, the library, and certificates")
    }

    @ViewBuilder private var shell: some View {
        #if os(macOS)
        NavigationSplitView {
            List(IZRoute.tabs, id: \.self, selection: sidebarSelection) { route in
                Label(route.title, systemImage: route.symbolName)
            }
            .navigationTitle("IyanZign")
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        } content: {
            NavigationStack {
                destination(for: model.route)
            }
            .navigationSplitViewColumnWidth(min: 420, ideal: 560, max: 820)
        } detail: {
            NavigationStack {
                MacOperationsDetailView(
                    statusMessage: model.statusMessage,
                    tunnelActive: model.tunnelActive,
                    isBusy: model.isBusy,
                    signingCount: model.signingQueue.count,
                    updateCount: pendingUpdateCount,
                    search: { isShowingSearch = true },
                    refresh: {
                        Task {
                            await model.refresh()
                            await catalog.refresh()
                        }
                    },
                    signAll: {
                        Task {
                            await model.processSigningQueue()
                        }
                    }
                )
            }
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 380)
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
                .badge(route == .library && pendingUpdateCount > 0 ? pendingUpdateCount : 0)
            }
        }
        #endif
    }

    @ViewBuilder
    private func destination(for route: IZRoute) -> some View {
        switch route {
        case .discover:
            IZDiscoverView()
        case .home:
            HomeCommandCenterView()
        case .library:
            IZLibraryView()
        case .certificates:
            IZCertificatesView()
        case .settings:
            IZSettingsHubView()
        case .sources:
            IZSourcesView()
        case .device:
            IZSettingsView(route: .device)
        case .backup:
            IZSettingsView(route: .backup)
        }
    }

    /// Hardware-keyboard commands shared by iPadOS and macOS.
    /// Dismiss the search field on the platform keyboard command that exists.
    ///
    /// Only the desktop pointer-free shell offers an exit command; the touch
    /// platforms dismiss search through the field itself, so this is a no-op there.
    private struct SearchExitCommand: ViewModifier {
        @Binding var isPresented: Bool

        func body(content: Content) -> some View {
            #if os(macOS)
            content.onExitCommand { isPresented = false }
            #else
            content
            #endif
        }
    }

    private var shortcutButtons: some View {
        ZStack {
            Button("Search") {
                isShowingSearch = true
            }
            .keyboardShortcut("f", modifiers: .command)
            Button("Discover") {
                model.route = .discover
            }
            .keyboardShortcut("1", modifiers: .command)
            Button("Home") {
                model.route = .home
            }
            .keyboardShortcut("2", modifiers: .command)
            Button("Library") {
                model.route = .library
            }
            .keyboardShortcut("3", modifiers: .command)
            Button("Certificates") {
                model.route = .certificates
            }
            .keyboardShortcut("4", modifiers: .command)
            Button("Settings") {
                model.route = .settings
            }
            .keyboardShortcut("5", modifiers: .command)
            Button("Refresh") {
                Task {
                    await model.refresh()
                    await catalog.refresh()
                }
            }
            .keyboardShortcut("r", modifiers: .command)
            Button("Sign All") {
                Task {
                    await model.processSigningQueue()
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// The detail column of the macOS shell: operational status and direct actions.
private struct MacOperationsDetailView: View {
    let statusMessage: String
    let tunnelActive: Bool
    let isBusy: Bool
    let signingCount: Int
    let updateCount: Int
    let search: () -> Void
    let refresh: () -> Void
    let signAll: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Operations")
                    .font(.title2.weight(.semibold))
                VStack(alignment: .leading, spacing: 10) {
                    Label(tunnelActive ? "Tunnel active" : "Tunnel stopped", systemImage: "network")
                    Label("\(signingCount) package(s) waiting", systemImage: "tray.full")
                    Label("\(updateCount) update(s) available", systemImage: "arrow.down.circle")
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .izBorderedCard()
                Button("Search", systemImage: "magnifyingglass", action: search)
                    .keyboardShortcut("f", modifiers: .command)
                Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                    .keyboardShortcut("r", modifiers: .command)
                Button("Sign & Install All", systemImage: "signature", action: signAll)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(isBusy || signingCount == 0)
                Spacer(minLength: 0)
            }
            .padding()
        }
        .navigationTitle("Detail")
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
