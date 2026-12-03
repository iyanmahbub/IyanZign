//
//  UnifiedGlobalSearchSheet.swift
//  IyanZign
//
//  One search field over every merged catalog entry, saved source, virtual
//  application, signing fact, and injection artifact. Results keep their type so
//  an application, feed, certificate, and library never look interchangeable.
//

import IyanZignCore
import SwiftUI

/// Result families offered by unified search.
enum IZSearchScope: String, CaseIterable, Identifiable, Sendable {
    case all
    case apps
    case sources
    case library
    case certificates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .apps: return "Apps"
        case .sources: return "Sources"
        case .library: return "Library"
        case .certificates: return "Certificates"
        }
    }
}

/// Shared search content used by the sheet and the floating top-level control.
struct UnifiedSearchPanel: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZCredentialModel.self)
    private var credentials

    @Binding var query: String
    @Binding var scope: IZSearchScope
    let dismiss: () -> Void

    @State private var libraries: [URL] = []

    var body: some View {
        List {
            Section {
                SearchFilterPillsView(
                    filters: IZSearchScope.allCases.map(\.title),
                    selection: scopeSelection
                )
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
            }
            if showApplications {
                applicationSection
            }
            if showSources {
                sourceSection
            }
            if showLibrary {
                librarySection
            }
            if showCertificates {
                certificateSection
            }
            if isEmpty {
                Section {
                    ContentUnavailableView.search(text: query)
                }
            }
            if query.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Search everything",
                        systemImage: "magnifyingglass",
                        description: Text("Applications, Bundle IDs, sources, installed copies, and signing facts.")
                    )
                }
            }
        }
        .listStyle(.plain)
        .task {
            loadLibraries()
        }
    }

    private var scopeSelection: Binding<String> {
        Binding(
            get: { scope.title },
            set: { title in
                scope = IZSearchScope.allCases.first { $0.title == title } ?? .all
            }
        )
    }

    private var needle: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var showApplications: Bool {
        scope == .all || scope == .apps
    }

    private var showSources: Bool {
        scope == .all || scope == .sources
    }

    private var showLibrary: Bool {
        scope == .all || scope == .library
    }

    private var showCertificates: Bool {
        scope == .all || scope == .certificates
    }

    private var matchingEntries: [IZCatalogEntry] {
        guard !needle.isEmpty else { return [] }
        return catalog.catalog.entries.filter { entry in
            let offers = entry.versionOffers.map(\.version.version).joined(separator: " ")
            let haystack = [
                entry.app.name,
                entry.app.bundleIdentifier ?? "",
                entry.app.developer ?? "",
                entry.app.subtitle ?? "",
                offers
            ]
            .joined(separator: " ")
            .lowercased()
            return haystack.contains(needle)
        }
    }

    private var matchingSources: [IZSavedSource] {
        guard !needle.isEmpty else { return [] }
        return catalog.sources.filter {
            $0.name.lowercased().contains(needle)
                || $0.url.absoluteString.lowercased().contains(needle)
        }
    }

    private var matchingLibrary: [IZVirtualApp] {
        guard !needle.isEmpty else { return [] }
        return model.applications.filter {
            $0.displayName.lowercased().contains(needle)
                || $0.bundleIdentifier.lowercased().contains(needle)
                || $0.sourceBundleIdentifier.lowercased().contains(needle)
        }
    }

    private var matchingLibraries: [URL] {
        guard !needle.isEmpty else { return [] }
        return libraries.filter { $0.lastPathComponent.lowercased().contains(needle) }
    }

    /// One certificate or profile surfaced by the current query.
    private struct CertificateMatch {
        let title: String
        let subtitle: String
        let symbol: String
    }

    private var matchingCertificates: [CertificateMatch] {
        guard !needle.isEmpty else { return [] }
        var results: [CertificateMatch] = []
        if let certificate = credentials.certificate {
            let haystack = [
                certificate.commonName,
                certificate.teamIdentifier ?? "",
                certificate.serialNumber
            ].joined(separator: " ").lowercased()
            if haystack.contains(needle) {
                results.append(
                    CertificateMatch(
                        title: certificate.commonName,
                        subtitle: certificate.teamIdentifier.map { "Team \($0)" } ?? certificate.statusLabel,
                        symbol: "checkmark.seal"
                    )
                )
            }
        }
        if let profile = credentials.profile {
            let haystack = [profile.name, profile.applicationIdentifier, profile.teamIdentifier]
                .joined(separator: " ")
                .lowercased()
            if haystack.contains(needle) {
                results.append(
                    CertificateMatch(
                        title: profile.name,
                        subtitle: profile.applicationIdentifier,
                        symbol: "doc.badge.gearshape"
                    )
                )
            }
        }
        return results
    }

    private var isEmpty: Bool {
        !needle.isEmpty
            && matchingEntries.isEmpty
            && matchingSources.isEmpty
            && matchingLibrary.isEmpty
            && matchingLibraries.isEmpty
            && matchingCertificates.isEmpty
    }

    @ViewBuilder private var applicationSection: some View {
        if !matchingEntries.isEmpty {
            Section("Applications") {
                ForEach(matchingEntries) { entry in
                    NavigationLink {
                        AppDetailSheetView(entry: entry)
                            .environment(model)
                    } label: {
                        SearchResultRowView(
                            title: entry.app.name,
                            subtitle: [entry.sourceLabel, entry.app.bundleIdentifier]
                                .compactMap { $0 }
                                .joined(separator: " · "),
                            iconURL: entry.app.iconURL
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder private var sourceSection: some View {
        if !matchingSources.isEmpty {
            Section("Sources") {
                ForEach(matchingSources) { source in
                    NavigationLink {
                        SourceDetailCatalogView(source: source)
                            .environment(catalog)
                    } label: {
                        SearchResultRowView(
                            title: source.name,
                            subtitle: source.url.host() ?? source.url.absoluteString,
                            systemImage: "square.stack.3d.down.right"
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder private var librarySection: some View {
        if !matchingLibrary.isEmpty || !matchingLibraries.isEmpty {
            Section("Library") {
                ForEach(matchingLibrary) { app in
                    SearchResultRowView(
                        title: app.displayName,
                        subtitle: app.bundleIdentifier,
                        systemImage: "square.stack.3d.up"
                    )
                }
                ForEach(matchingLibraries, id: \.path) { url in
                    NavigationLink {
                        TweakVaultInjectorView(initialLibrary: url)
                    } label: {
                        SearchResultRowView(
                            title: url.lastPathComponent,
                            subtitle: "Injection vault",
                            systemImage: "shippingbox"
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder private var certificateSection: some View {
        if !matchingCertificates.isEmpty {
            Section("Certificates") {
                ForEach(matchingCertificates, id: \.title) { result in
                    NavigationLink {
                        WalletCertificateCardView()
                            .environment(credentials)
                            .environment(model)
                    } label: {
                        SearchResultRowView(
                            title: result.title,
                            subtitle: result.subtitle,
                            systemImage: result.symbol
                        )
                    }
                }
            }
        }
    }

    private func loadLibraries() {
        let directory = IZAppPaths.injectionVaultDirectory
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        libraries = contents.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

struct UnifiedGlobalSearchSheet: View {
    @Environment(\.dismiss)
    private var dismiss

    @State private var query = ""
    @State private var scope = IZSearchScope.all

    var body: some View {
        NavigationStack {
            UnifiedSearchPanel(query: $query, scope: $scope) {
                dismiss()
            }
            .navigationTitle("Search All")
            .searchable(text: $query, prompt: "Apps, Bundle IDs, sources, certificates")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Floating search surface. The dimmed backdrop and the expanded panel share a
/// high z-index layer, so the first tap dismisses search instead of reaching a
/// card underneath it.
struct FloatingUnifiedSearchOverlay: View {
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var scope = IZSearchScope.all
    @FocusState private var isFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismiss()
                    }
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search apps, sources, library, certificates", text: $query)
                            .focused($isFocused)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .submitLabel(.search)
                            .onSubmit {
                                isFocused = false
                            }
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                        Button("Cancel") {
                            dismiss()
                        }
                        .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                    }
                    UnifiedSearchPanel(query: $query, scope: $scope) {
                        dismiss()
                    }
                    .frame(maxHeight: min(proxy.size.height * 0.62, 560))
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.top, 8)
                }
                .padding(.horizontal, 12)
                .padding(.top, proxy.safeAreaInsets.top + 6)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            isFocused = true
        }
        .accessibilityAddTraits(.isModal)
    }

    private func dismiss() {
        isFocused = false
        withAnimation(.snappy(duration: 0.22)) {
            isPresented = false
        }
    }
}
