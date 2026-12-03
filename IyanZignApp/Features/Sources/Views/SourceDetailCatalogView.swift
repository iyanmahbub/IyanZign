//
//  SourceDetailCatalogView.swift
//  IyanZign
//
//  One saved source in full: its health, the applications it serves, and the
//  hide and remove controls. The list is the merged catalog filtered to the
//  entries this source carries, so the counts here match Discover.
//

import SwiftUI

struct SourceDetailCatalogView: View {
    let source: IZSavedSource

    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZAppModel.self)
    private var model

    private var entries: [IZCatalogEntry] {
        catalog.catalog.entries.filter { entry in
            entry.sources.contains { $0.id == source.url.absoluteString }
        }
    }

    var body: some View {
        List {
            Section("Source") {
                LabeledContent("Name", value: source.name)
                LabeledContent("Address", value: source.url.host() ?? source.url.absoluteString)
                LabeledContent("Added", value: source.addedAt.formatted(date: .abbreviated, time: .omitted))
                let health = catalog.health(for: source)
                LabeledContent("Health", value: health.state.rawValue.capitalized)
                Text(health.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Hidden from refresh", isOn: Binding(
                    get: { source.isHidden },
                    set: { catalog.setHidden($0, for: source) }
                ))
                Button("Refresh this catalog") {
                    Task {
                        await catalog.refresh()
                    }
                }
                .disabled(catalog.isBusy)
                Button("Remove source", role: .destructive) {
                    Task {
                        await catalog.remove(source)
                    }
                }
            }
            Section("Applications (\(entries.count))") {
                if entries.isEmpty {
                    Text("No applications from this source are in the catalog yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entry in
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
            Section("Share") {
                IZQRCodeView(text: source.url.absoluteString)
                    .frame(maxWidth: 160)
                    .frame(maxWidth: .infinity)
                Text(source.url.absoluteString)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .navigationTitle(source.name)
    }
}
