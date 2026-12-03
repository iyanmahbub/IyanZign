//
//  SourceShelvesView.swift
//  IyanZign
//
//  One shelf per source, including its freshness and a retry action. A source
//  that cannot be reached still shows its last complete snapshot, so offline
//  browsing is useful instead of empty.
//

import SwiftUI

/// Ordering offered by the catalog toolbar.
enum IZDiscoverSort: String, CaseIterable, Identifiable, Sendable {
    case recentlyUpdated
    case name
    case source

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyUpdated: return "Recently updated"
        case .name: return "Name"
        case .source: return "Source"
        }
    }
}

struct DiscoverSourceShelves: View {
    @Environment(IZCatalogModel.self)
    private var catalog

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Sources")
                .font(.title3.weight(.semibold))
                .padding(.horizontal)
            ForEach(catalog.prioritizedSources) { source in
                if !catalog.entries(from: source).isEmpty {
                    shelf(for: source)
                }
            }
        }
    }

    private func shelf(for source: IZSavedSource) -> some View {
        let entries = catalog.entries(from: source)
        let health = catalog.health(for: source)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if source.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Pinned source")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name)
                        .font(.headline)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(health.state == .healthy ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(health.detail)
                        if let checked = health.checkedAt {
                            Text("·")
                            Text(checked, style: .relative)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    Task {
                        await catalog.retry(source)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Retry \(source.name)")
                NavigationLink {
                    SourceDetailCatalogView(source: source)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open \(source.name)")
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(entries.prefix(10)) { entry in
                        NavigationLink(value: entry.id) {
                            VStack(alignment: .leading, spacing: 5) {
                                IZIconView(url: entry.app.iconURL, size: 54)
                                Text(entry.app.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                if let version = entry.app.latestVersion?.version {
                                    Text(version)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 92, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}
