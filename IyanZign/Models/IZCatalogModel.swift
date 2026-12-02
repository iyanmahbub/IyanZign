//
//  IZCatalogModel.swift
//  IyanZign
//
//  Catalog state. The list of sources belongs to the user and is persisted; the
//  catalog itself is derived from the network and never edited by hand. Keeping
//  both here means a view can ask one question — "what should I show" — and get
//  an answer that already accounts for the category filter and the search text.
//

import Foundation
import IyanZignCore
import Observation

/// A source the user added, as it is persisted.
struct IZSavedSource: Codable, Sendable, Identifiable, Equatable {
    /// Stable identifier of the entry.
    let id: UUID
    /// Feed address.
    let url: URL
    /// Name the feed last advertised.
    var name: String
    /// Moment the source was added.
    let addedAt: Date
}

/// Catalog state shared by the Discover and Sources screens.
@MainActor
@Observable
final class IZCatalogModel {
    /// Sources the user added, in the order they were added.
    private(set) var sources: [IZSavedSource] = []
    /// Merged catalog of everything the sources serve.
    private(set) var catalog: IZCatalog = .empty
    /// Whether a fetch is running.
    private(set) var isBusy = false
    /// One-line result of the last operation.
    var statusMessage = "Add a source to browse a catalog."
    /// Category the Discover screen filters by.
    var selectedCategory: IZCatalogCategory = .all
    /// Search text entered on the Discover screen.
    var searchText = ""
    /// Moment the catalog was last refreshed.
    private(set) var lastUpdated: Date?

    private let service: RepositoryFeedService
    private let defaults: UserDefaults

    private static let storageKey = "IZSavedSources"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.service = RepositoryFeedService()
        self.sources = Self.decodeSources(defaults.data(forKey: Self.storageKey))
    }

    /// Act on a deep link or a document the system handed to the application.
    func handle(_ url: URL) async {
        guard let link = IZDeepLink(url: url) else {
            return
        }
        if case .addSource(let feed) = link.action {
            await addSource(feed.absoluteString)
        }
    }

    // MARK: - Derived values

    /// Entries the Discover screen shows: category filter, then search.
    var visibleEntries: [IZCatalogEntry] {
        let inCategory = catalog.entries(in: selectedCategory)
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return inCategory }
        let matches = Set(catalog.search(needle).map(\.id))
        return inCategory.filter { matches.contains($0.id) }
    }

    /// Entries shown in the featured carousel.
    var featuredEntries: [IZCatalogEntry] {
        Array(catalog.entries.prefix(8))
    }

    /// Entries released or updated recently.
    var recentEntries: [IZCatalogEntry] {
        catalog.recentlyUpdated()
    }

    /// Whether the catalog has anything to show.
    var isEmpty: Bool {
        catalog.entries.isEmpty
    }

    /// Applications in `category`.
    func count(in category: IZCatalogCategory) -> Int {
        catalog.entries(in: category).count
    }

    /// Every category the filter bar offers.
    var categories: [IZCatalogCategory] {
        IZCatalogCategory.allCases
    }

    // MARK: - Sources

    /// Add a source by address, keeping it only when it answers with a feed.
    @discardableResult
    func addSource(_ text: String) async -> Bool {
        guard let url = Self.normalizedURL(text) else {
            statusMessage = "That is not a web address."
            return false
        }
        guard !sources.contains(where: { $0.url == url }) else {
            statusMessage = "That source is already in the list."
            return false
        }
        isBusy = true
        defer { isBusy = false }
        let load = await service.load(url, maximumAge: 0)
        guard let feed = load.feed else {
            statusMessage = load.failure ?? "That address did not answer with a source feed."
            return false
        }
        sources.append(IZSavedSource(id: UUID(), url: url, name: feed.source.name, addedAt: Date()))
        persist()
        statusMessage = "Added \(feed.source.name)."
        await refresh()
        return true
    }

    /// Remove a source and rebuild the catalog.
    func remove(_ source: IZSavedSource) async {
        sources.removeAll { $0.id == source.id }
        persist()
        if sources.isEmpty {
            catalog = .empty
            lastUpdated = nil
            statusMessage = "No sources remain."
            return
        }
        await refresh()
    }

    /// Bring every feed up to date.
    func refresh() async {
        guard !isBusy else { return }
        guard !sources.isEmpty else {
            catalog = .empty
            statusMessage = "Add a source to browse a catalog."
            return
        }
        isBusy = true
        defer { isBusy = false }
        let merged = await service.catalog(for: sources.map(\.url))
        catalog = merged
        lastUpdated = Date()
        if merged.entries.isEmpty {
            statusMessage = "No source answered with applications."
        } else {
            statusMessage = "\(merged.entries.count) apps from \(merged.sources.count) sources."
        }
    }

    /// Forget cached feeds and fetch again.
    func reloadEverything() async {
        await service.invalidate()
        await service.resumePausedSources()
        await refresh()
    }

    /// The sources as a portable JSON document.
    var exportedSources: Data {
        let payload = sources.map { ["name": $0.name, "url": $0.url.absoluteString] }
        let document: [String: Any] = ["version": 1, "sources": payload]
        return (try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted])) ?? Data()
    }

    /// Import sources from a document produced by `exportedSources`, or from a
    /// plain list of addresses. Returns how many sources were added.
    @discardableResult
    func importSources(from data: Data) async -> Int {
        let addresses = Self.addresses(in: data)
        var added = 0
        for address in addresses {
            let inserted = await addSource(address)
            added += inserted ? 1 : 0
        }
        return added
    }

    /// Load the starter catalog that ships with the application.
    func loadStarterSources() async {
        guard sources.isEmpty else { return }
        guard let url = Bundle.main.url(forResource: "default-sources", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return
        }
        await importSources(from: data)
    }

    // MARK: - Private

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(sources) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func decodeSources(_ data: Data?) -> [IZSavedSource] {
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([IZSavedSource].self, from: data) else { return [] }
        return decoded
    }

    private static func addresses(in data: Data) -> [String] {
        if let object = try? JSONSerialization.jsonObject(with: data) {
            if let list = object as? [String] {
                return list
            }
            if let dictionary = object as? [String: Any],
               let entries = dictionary["sources"] as? [[String: Any]] {
                return entries.compactMap { entry in
                    (entry["url"] as? String) ?? (entry["address"] as? String)
                }
            }
        }
        return []
    }

    /// Accept `example.com/feed.json` as well as a full address.
    static func normalizedURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate), url.host() != nil else { return nil }
        return url
    }
}
