//
//  IZDiscoverView.swift
//  IyanZign
//
//  Featured applications from every source, one card per application even when
//  several sources carry it. The filter bar counts each category from the merged
//  catalog, so the number on a chip is the number the grid shows.
//

import IyanZignCore
import SwiftUI

struct IZDiscoverView: View {
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(IZAppModel.self)
    private var model
    @State private var query = ""

    private let columns = [GridItem(.adaptive(minimum: 148), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if catalog.isEmpty {
                    emptyState
                } else {
                    featuredCarousel
                    filterBar
                    applicationGrid
                }
            }
            .padding(.vertical, 16)
        }
        .navigationTitle("Discover")
        .navigationDestination(for: String.self) { identifier in
            if let entry = catalog.catalog.entries.first(where: { $0.id == identifier }) {
                IZDiscoverDetailView(entry: entry)
            }
        }
        .searchable(text: $query, prompt: "Search applications and developers")
        .onChange(of: query) { _, value in
            catalog.searchText = value
        }
        .refreshable {
            await catalog.refresh()
        }
        .task {
            if catalog.isEmpty {
                await catalog.loadStarterSources()
                await catalog.refresh()
            }
        }
    }

    // MARK: - Sections

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No catalog yet", systemImage: "sparkle.magnifyingglass")
        } description: {
            Text("Add a source feed and every application it lists appears here.")
        } actions: {
            Button("Refresh") {
                Task {
                    await catalog.refresh()
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private var featuredCarousel: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Featured")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(catalog.featuredEntries) { entry in
                        NavigationLink(value: entry.id) {
                            featuredCard(entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func featuredCard(_ entry: IZCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            IZIconView(url: entry.app.iconURL, size: 72)
            Text(entry.app.name)
                .font(.headline)
                .lineLimit(1)
            Text(entry.app.developer ?? entry.app.source.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(entry.sourceLabel)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(width: 168, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(catalog.categories) { category in
                    let selected = catalog.selectedCategory == category
                    Button {
                        catalog.selectedCategory = category
                    } label: {
                        HStack(spacing: 6) {
                            Text(category.title)
                            Text("\(catalog.count(in: category))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    private var applicationGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("New & Updated")
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(catalog.visibleEntries) { entry in
                    NavigationLink(value: entry.id) {
                        gridCell(entry)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    private func gridCell(_ entry: IZCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            IZIconView(url: entry.app.iconURL, size: 60)
            Text(entry.app.name)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text(entry.app.developer ?? entry.app.source.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if entry.isAvailableFromMultipleSources {
                Text(entry.sourceLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .padding(.horizontal)
    }
}

/// Icon with a deterministic placeholder while the image loads or is missing.
struct IZIconView: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFit()
            default:
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "app.dashed")
                            .font(.system(size: size * 0.34))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

#Preview {
    NavigationStack {
        IZDiscoverView()
            .environment(IZCatalogModel())
            .environment(IZAppModel())
    }
}
