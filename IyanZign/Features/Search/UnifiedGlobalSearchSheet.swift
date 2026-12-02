//
//  UnifiedGlobalSearchSheet.swift
//  IyanZign
//
//  One search field over every merged catalog entry, every saved source, and the
//  local injection vault. Results keep their type, so an application, feed, and
//  library never look like the same kind of object.
//

import IyanZignCore
import SwiftUI

struct UnifiedGlobalSearchSheet: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(\.dismiss)
    private var dismiss

    @State private var query = ""
    @State private var libraries: [URL] = []

    var body: some View {
        NavigationStack {
            List {
                if !matchingEntries.isEmpty {
                    Section("Applications") {
                        ForEach(matchingEntries) { entry in
                            NavigationLink {
                                AppDetailSheetView(entry: entry)
                                    .environment(model)
                            } label: {
                                HStack(spacing: 12) {
                                    IZIconView(url: entry.app.iconURL, size: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.app.name)
                                            .lineLimit(1)
                                        Text(entry.sourceLabel)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !matchingSources.isEmpty {
                    Section("Sources") {
                        ForEach(matchingSources) { source in
                            NavigationLink {
                                SourceDetailCatalogView(source: source)
                                    .environment(catalog)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name)
                                    Text(source.url.host() ?? source.url.absoluteString)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !matchingLibraries.isEmpty {
                    Section("Injection Vault") {
                        ForEach(matchingLibraries, id: \.path) { url in
                            NavigationLink {
                                TweakVaultInjectorView(initialLibrary: url)
                            } label: {
                                Label(url.lastPathComponent, systemImage: "shippingbox")
                            }
                        }
                    }
                }
                if query.isEmpty {
                    ContentUnavailableView(
                        "Search all",
                        systemImage: "magnifyingglass",
                        description: Text("Applications, sources, versions, and injection libraries.")
                    )
                } else if matchingEntries.isEmpty && matchingSources.isEmpty && matchingLibraries.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("Search All")
            .searchable(text: $query, prompt: "Applications, sources, tweaks")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .task {
                loadLibraries()
            }
        }
    }

    private var needle: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var matchingEntries: [IZCatalogEntry] {
        guard !needle.isEmpty else {
            return []
        }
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
        guard !needle.isEmpty else {
            return []
        }
        return catalog.sources.filter {
            $0.name.lowercased().contains(needle)
                || ($0.url.host() ?? "").lowercased().contains(needle)
        }
    }

    private var matchingLibraries: [URL] {
        guard !needle.isEmpty else {
            return []
        }
        return libraries.filter { $0.lastPathComponent.lowercased().contains(needle) }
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
