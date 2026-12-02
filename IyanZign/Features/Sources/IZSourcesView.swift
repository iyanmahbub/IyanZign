//
//  IZSourcesView.swift
//  IyanZign
//
//  The catalog the user controls. A source is added by address, kept only when
//  it answers with a feed, and removed with a swipe. The list can be exported as
//  JSON and imported again, so a curated catalog moves between devices without a
//  server in between.
//

import SwiftUI
import UniformTypeIdentifiers

struct IZSourcesView: View {
    @Environment(IZCatalogModel.self)
    private var catalog
    @State private var isAdding = false
    @State private var isShowingExport = false
    @State private var isImporting = false

    var body: some View {
        List {
            if catalog.sources.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No sources", systemImage: "square.stack.3d.down.right")
                    } description: {
                        Text("A source is a JSON feed. Add one by address, or import a list.")
                    } actions: {
                        Button("Add a source") {
                            isAdding = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                Section("Sources") {
                    ForEach(catalog.sources) { source in
                        row(for: source)
                    }
                    .onDelete { offsets in
                        let doomed = offsets.compactMap { index in
                            catalog.sources.indices.contains(index) ? catalog.sources[index] : nil
                        }
                        Task {
                            for source in doomed {
                                await catalog.remove(source)
                            }
                        }
                    }
                }
            }
            Section("Catalog") {
                LabeledContent("Applications", value: "\(catalog.catalog.entries.count)")
                LabeledContent("Sources answering", value: "\(catalog.catalog.sources.count)")
                if let updated = catalog.lastUpdated {
                    LabeledContent("Updated", value: updated.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Refresh now") {
                    Task {
                        await catalog.reloadEverything()
                    }
                }
                .disabled(catalog.isBusy)
            }
        }
        .navigationTitle("Sources")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isAdding = true
                } label: {
                    Label("Add source", systemImage: "plus")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Import a source list…") {
                        isImporting = true
                    }
                    Button("Export this source list") {
                        isShowingExport = true
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isAdding) {
            IZSourceAddSheet()
        }
        .sheet(isPresented: $isShowingExport) {
            IZSourceExportSheet(document: catalog.exportedSources)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            Task {
                await importSources(result)
            }
        }
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
    }

    private func row(for source: IZSavedSource) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(source.name)
                .font(.subheadline.weight(.medium))
            Text(source.url.host() ?? source.url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Added \(source.addedAt.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if catalog.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
            Text(catalog.statusMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func importSources(_ result: Result<URL, Error>) async {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            guard let data = try? Data(contentsOf: url) else {
                catalog.statusMessage = "That file could not be read."
                return
            }
            let added = await catalog.importSources(from: data)
            catalog.statusMessage = added == 0
                ? "That file did not carry a source this build can read."
                : "Imported \(added) source(s)."
        case .failure(let error):
            catalog.statusMessage = error.localizedDescription
        }
    }
}

#Preview {
    NavigationStack {
        IZSourcesView()
            .environment(IZCatalogModel())
    }
}
