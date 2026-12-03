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
    @Environment(IZAppModel.self)
    private var appModel
    @State private var isAdding = false
    @State private var isShowingExport = false
    @State private var isImporting = false
    @State private var isShowingQRImport = false
    @State private var isPasting = false
    @State private var pastedAddress = ""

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
                    ForEach(visibleSources) { source in
                        row(for: source)
                    }
                    .onMove { source, destination in
                        catalog.moveSources(from: source, to: destination)
                    }
                    .onDelete { offsets in
                        let doomed = offsets.compactMap { index in
                            visibleSources.indices.contains(index) ? visibleSources[index] : nil
                        }
                        Task {
                            for source in doomed {
                                await catalog.remove(source)
                            }
                        }
                    }
                }
                if !hiddenSources.isEmpty {
                    Section("Hidden") {
                        ForEach(hiddenSources) { source in
                            row(for: source)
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
        .navigationTitle("Catalog & Sources")
        .toolbar {
            #if !os(macOS)
            ToolbarItem(placement: .primaryAction) {
                EditButton()
                    .disabled(catalog.prioritizedSources.count < 2)
            }
            #endif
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
                    Button("Paste from clipboard") {
                        if let value = IZPasteboard.string {
                            pastedAddress = value
                        }
                        isPasting = true
                    }
                    Button("Scan QR code") {
                        isShowingQRImport = true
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
        .sheet(isPresented: $isPasting) {
            IZSourcePasteSheet(address: $pastedAddress) { value in
                Task {
                    await catalog.addSource(value)
                }
            }
        }
        .sheet(isPresented: $isShowingQRImport) {
            IZSourceQRImportSheet { value in
                Task {
                    await catalog.addSource(value)
                }
            }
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
        .task {
            await adoptSharedSource()
        }
        .onChange(of: appModel.pendingSharedSource) {
            Task {
                await adoptSharedSource()
            }
        }
    }

    /// Add a feed the share sheet handed over, then clear the handoff.
    private func adoptSharedSource() async {
        guard let feed = appModel.pendingSharedSource else {
            return
        }
        appModel.pendingSharedSource = nil
        await catalog.addSource(feed.absoluteString)
    }

    private var visibleSources: [IZSavedSource] {
        catalog.prioritizedSources.filter { !$0.isHidden }
    }

    private var hiddenSources: [IZSavedSource] {
        catalog.prioritizedSources.filter(\.isHidden)
    }

    private func row(for source: IZSavedSource) -> some View {
        NavigationLink {
            SourceDetailCatalogView(source: source)
        } label: {
            summary(for: source)
        }
        .contextMenu {
            actions(for: source)
        }
    }

    private func summary(for source: IZSavedSource) -> some View {
        let health = catalog.health(for: source)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if source.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Pinned")
                }
                Text(source.name)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 6)
                healthBadge(health)
            }
            Text(source.url.host() ?? source.url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(health.detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
        .opacity(source.isHidden ? 0.55 : 1)
    }

    @ViewBuilder
    private func actions(for source: IZSavedSource) -> some View {
        Button {
            catalog.setHidden(!source.isHidden, for: source)
            catalog.statusMessage = source.isHidden
                ? "\(source.name) is back in the catalog."
                : "\(source.name) is hidden and will not be refreshed."
        } label: {
            Label(
                source.isHidden ? "Show source" : "Hide source",
                systemImage: source.isHidden ? "eye" : "eye.slash"
            )
        }
        Button {
            catalog.setFavorite(!source.isFavorite, for: source)
            catalog.statusMessage = source.isFavorite
                ? "\(source.name) is no longer pinned."
                : "\(source.name) is pinned to the top."
        } label: {
            Label(
                source.isFavorite ? "Unpin source" : "Pin to top",
                systemImage: source.isFavorite ? "star.slash" : "star"
            )
        }
        Button {
            Task {
                await catalog.retry(source)
            }
        } label: {
            Label("Retry source", systemImage: "arrow.clockwise")
        }
        Button {
            IZPasteboard.copy(source.url.absoluteString)
            catalog.statusMessage = "Copied the address of \(source.name)."
        } label: {
            Label("Copy address", systemImage: "doc.on.doc")
        }
        Button(role: .destructive) {
            Task {
                await catalog.remove(source)
            }
        } label: {
            Label("Remove source", systemImage: "trash")
        }
    }

    private func healthBadge(_ health: IZSourceHealth) -> some View {
        let symbol: String
        let tint: Color
        switch health.state {
        case .healthy:
            symbol = "checkmark.circle.fill"
            tint = .green
        case .checking:
            symbol = "arrow.triangle.2.circlepath"
            tint = .blue
        case .unreachable:
            symbol = "exclamationmark.triangle.fill"
            tint = .orange
        case .unknown:
            symbol = "circle.dashed"
            tint = .secondary
        }
        return Image(systemName: symbol)
            .font(.caption)
            .foregroundStyle(tint)
            .accessibilityLabel(health.state.rawValue)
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
