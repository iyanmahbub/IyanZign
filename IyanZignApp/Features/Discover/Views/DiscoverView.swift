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
    @Environment(IZCredentialModel.self)
    private var credentials
    @State private var query = ""
    @State private var isEditingOrder = false
    @State private var sort: IZDiscoverSort = .recentlyUpdated
    @AppStorage("IZDiscoverSectionOrder")
    private var storedOrder = "featured,new,recent,sources,news"

    private let columns = [GridItem(.adaptive(minimum: 148), spacing: 16)]

    private var sectionOrder: [String] {
        let known = ["featured", "new", "recent", "sources", "news"]
        let stored = storedOrder.split(separator: ",").map(String.init)
        return known.sorted {
            (stored.firstIndex(of: $0) ?? Int.max) < (stored.firstIndex(of: $1) ?? Int.max)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if catalog.isEmpty {
                    emptyState
                } else {
                    ForEach(sectionOrder, id: \.self) { section in
                        switch section {
                        case "featured":
                            featuredCarousel
                        case "new":
                            filterBar
                            applicationGrid
                        case "recent":
                            recentRow
                        case "sources":
                            DiscoverSourceShelves()
                                .environment(catalog)
                        case "news":
                            newsFeed
                        default:
                            EmptyView()
                        }
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(IZDiscoverSort.allCases) {
                            Text($0.title).tag($0)
                        }
                    }
                    Button {
                        isEditingOrder = true
                    } label: {
                        Label("Arrange sections", systemImage: "rectangle.3.group")
                    }
                } label: {
                    Label("View options", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
        }
        .appStoreHeader(
            updateCount: model.availableUpdates(in: catalog.catalog).count,
            avatar: nil,
            accountName: credentials.certificate?.commonName,
            onUpdates: { model.route = .library },
            onAccount: { model.route = .settings }
        )
        .sheet(isPresented: $isEditingOrder) {
            IZDiscoverOrderEditor(order: $storedOrder)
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
                ForEach(sortedEntries) { entry in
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

    private var sortedEntries: [IZCatalogEntry] {
        switch sort {
        case .recentlyUpdated:
            return catalog.visibleEntries
        case .name:
            return catalog.visibleEntries.sorted {
                $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending
            }
        case .source:
            return catalog.visibleEntries.sorted {
                $0.app.source.name.localizedStandardCompare($1.app.source.name) == .orderedAscending
            }
        }
    }

    private var recentRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Recently updated")
            if catalog.recentEntries.isEmpty {
                Text("Nothing has been updated in the last two weeks.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(catalog.recentEntries.prefix(8)) { entry in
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
    }

    private var newsFeed: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("News")
            if catalog.catalog.news.isEmpty {
                Text("Sources have not published any news.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            } else {
                ForEach(catalog.catalog.news.prefix(6)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                            Spacer(minLength: 8)
                            if let date = item.date {
                                Text(date, format: .dateTime.year().month().day())
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let caption = item.caption, !caption.isEmpty {
                            Text(caption)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 4)
                }
            }
        }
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

/// Reorder the Discover sections. The order is stored as a comma list.
private struct IZDiscoverOrderEditor: View {
    @Binding var order: String
    @Environment(\.dismiss)
    private var dismiss

    private var items: [String] {
        order.split(separator: ",").map(String.init)
    }

    private var titles: [String: String] {
        ["featured": "Featured", "new": "New & Updated", "recent": "Recently updated", "news": "News"]
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(items, id: \.self) { item in
                    Text(titles[item] ?? item)
                }
                .onMove { source, destination in
                    var updated = items
                    updated.move(fromOffsets: source, toOffset: destination)
                    order = updated.joined(separator: ",")
                }
            }
            .navigationTitle("Section order")
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
                #endif
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        IZDiscoverView()
            .environment(IZCatalogModel())
            .environment(IZAppModel())
    }
}
