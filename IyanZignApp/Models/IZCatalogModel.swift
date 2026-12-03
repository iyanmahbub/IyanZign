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

/// The one ordering rule for the source list, kept as a pure function so the
/// model, the interface, and the tests cannot disagree about it.
enum IZSourceOrdering {
    /// Pinned sources first, then explicit rank, then insertion order.
    ///
    /// A record written before ranks existed carries `rank == nil` and keeps
    /// its position by `addedAt`, so upgrading never shuffles a user's list.
    static func ordered(_ sources: [IZSavedSource]) -> [IZSavedSource] {
        sources.sorted { left, right in
            if left.isFavorite != right.isFavorite {
                return left.isFavorite
            }
            if let leftRank = left.rank, let rightRank = right.rank {
                return leftRank < rightRank
            }
            if left.rank != nil { return true }
            if right.rank != nil { return false }
            return left.addedAt < right.addedAt
        }
    }

    /// Re-assign consecutive ranks for a list the user just rearranged.
    static func ranked(_ sources: [IZSavedSource]) -> [IZSavedSource] {
        sources.enumerated().map { index, source in
            var updated = source
            updated.rank = index
            return updated
        }
    }
}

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
    /// Whether the source stays in the list but is omitted from refreshes.
    var isHidden: Bool
    /// Whether the source is pinned above the other sources.
    var isFavorite: Bool
    /// Explicit position in the list, assigned when the user reorders.
    ///
    /// Older records decode without a rank and fall back to `addedAt`, so the
    /// stored format stays readable in both directions.
    var rank: Int?

    init(
        id: UUID = UUID(),
        url: URL,
        name: String,
        addedAt: Date = Date(),
        isHidden: Bool = false,
        isFavorite: Bool = false,
        rank: Int? = nil
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.addedAt = addedAt
        self.isHidden = isHidden
        self.isFavorite = isFavorite
        self.rank = rank
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        url = try container.decode(URL.self, forKey: .url)
        name = try container.decode(String.self, forKey: .name)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        rank = try container.decodeIfPresent(Int.self, forKey: .rank)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case url
        case name
        case addedAt
        case isHidden
        case isFavorite
        case rank
    }
}

/// Last observed health of one source.
struct IZSourceHealth: Sendable, Equatable {
    enum State: String, Sendable {
        case unknown
        case checking
        case healthy
        case unreachable
    }

    var state: State
    var detail: String
    var checkedAt: Date?
}

/// Starter catalog resource shape.
private struct IZStarterCatalog: Decodable {
    struct Entry: Decodable {
        let name: String
        let url: URL
    }

    let sources: [Entry]
}

/// Catalog state shared by the Discover and Sources screens.
@MainActor
@Observable
final class IZCatalogModel {
    /// The stored property is named `catalog`, which would shadow the type.
    /// The alias keeps `IZCatalog` resolvable in every later declaration.
    typealias Catalog = IZCatalog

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
    /// Health keyed by the feed address. Offline feeds are skipped, not allowed
    /// to interrupt a refresh.
    private(set) var sourceHealth: [String: IZSourceHealth] = [:]

    private let service: RepositoryFeedService
    private let defaults: UserDefaults
    private let snapshots: CatalogSnapshotStore
    /// Last persisted snapshot for each source, used while offline.
    private(set) var offlineSnapshots: [String: IZCatalogSnapshot] = [:]

    private static let storageKey = "IZSavedSources"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.service = RepositoryFeedService()
        self.sources = Self.decodeSources(defaults.data(forKey: Self.storageKey))
        self.snapshots = CatalogSnapshotStore()
        self.offlineSnapshots = snapshots.loadAll(for: sources)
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

    /// Sources that participate in the next refresh.
    var activeSources: [IZSavedSource] {
        sources.filter { !$0.isHidden }
    }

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
            let message = load.failure ?? "That address did not answer with a source feed."
            sourceHealth[url.absoluteString] = IZSourceHealth(
                state: .unreachable,
                detail: message,
                checkedAt: Date()
            )
            statusMessage = message
            return false
        }
        let name = Self.displayName(remote: feed.source.name, url: url)
        sources.append(IZSavedSource(url: url, name: name))
        sourceHealth[url.absoluteString] = IZSourceHealth(
            state: .healthy,
            detail: "\(feed.apps.count) applications",
            checkedAt: Date()
        )
        persist()
        statusMessage = "Added \(name)."
        isBusy = false
        await refresh()
        return true
    }

    /// Hide or reveal a source without deleting it.
    func setHidden(_ hidden: Bool, for source: IZSavedSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else {
            return
        }
        sources[index].isHidden = hidden
        persist()
    }

    /// Pin a source to the top of source shelves and the source list.
    func setFavorite(_ favorite: Bool, for source: IZSavedSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else {
            return
        }
        sources[index].isFavorite = favorite
        persist()
    }

    /// Sources ordered by pin first, then by the user's insertion order.
    var prioritizedSources: [IZSavedSource] {
        IZSourceOrdering.ordered(sources)
    }

    /// Assign consecutive ranks from a new display order.
    ///
    /// The caller passes the list exactly as the user now sees it. Ranks are
    /// written for every source and pinned sources keep their pin, so the
    /// ordering survives a relaunch without depending on insertion time.
    func reorderSources(_ ordered: [IZSavedSource]) {
        for ranked in IZSourceOrdering.ranked(ordered) {
            guard let position = sources.firstIndex(where: { $0.id == ranked.id }) else { continue }
            sources[position].rank = ranked.rank
        }
        persist()
    }

    /// Move sources in the display order, the form SwiftUI's `onMove` supplies.
    ///
    /// The move is applied to the visible list only; hidden sources keep their
    /// identity, so revealing one later places it by its rank.
    func moveSources(from source: IndexSet, to destination: Int) {
        var ordered = prioritizedSources
        ordered.move(fromOffsets: source, toOffset: destination)
        // Ranks are re-assigned over the whole list, so a move among visible
        // entries keeps every other entry stable.
        reorderSources(ordered)
    }

    /// Retry one source and rebuild the merged catalog.
    func retry(_ source: IZSavedSource) async {
        let load = await service.load(source.url, maximumAge: 0)
        if let feed = load.feed {
            try? snapshots.save(feed: feed, feedURL: source.url)
            offlineSnapshots[source.url.absoluteString] = IZCatalogSnapshot(feed: feed, storedAt: Date())
            sourceHealth[source.url.absoluteString] = IZSourceHealth(
                state: .healthy,
                detail: "\(feed.apps.count) applications",
                checkedAt: Date()
            )
        } else {
            sourceHealth[source.url.absoluteString] = IZSourceHealth(
                state: .unreachable,
                detail: load.failure ?? "No feed",
                checkedAt: Date()
            )
        }
        await refresh()
    }

    /// Entries one source contributed to the merged catalog.
    func entries(from source: IZSavedSource) -> [IZCatalogEntry] {
        catalog.entries.filter { entry in
            entry.sources.contains { $0.id == source.url.absoluteString }
        }
    }

    /// Last health observation for `source`.
    func health(for source: IZSavedSource) -> IZSourceHealth {
        sourceHealth[source.url.absoluteString]
            ?? IZSourceHealth(state: .unknown, detail: "Not checked yet", checkedAt: nil)
    }

    /// Remove a source and rebuild the catalog.
    func remove(_ source: IZSavedSource) async {
        sources.removeAll { $0.id == source.id }
        sourceHealth.removeValue(forKey: source.url.absoluteString)
        persist()
        if sources.isEmpty {
            catalog = .empty
            lastUpdated = nil
            statusMessage = "No sources remain."
            return
        }
        await refresh()
    }

    /// Bring every feed up to date. Each request finishes independently and a
    /// failed feed only changes its own health entry.
    func refresh() async {
        guard !isBusy else { return }
        let active = activeSources
        guard !active.isEmpty else {
            catalog = .empty
            statusMessage = sources.isEmpty
                ? "Add a source to browse a catalog."
                : "Every source is hidden."
            return
        }
        isBusy = true
        defer { isBusy = false }
        for source in active {
            sourceHealth[source.url.absoluteString] = IZSourceHealth(
                state: .checking,
                detail: "Checking",
                checkedAt: sourceHealth[source.url.absoluteString]?.checkedAt
            )
        }
        let loads = await service.loads(for: active.map(\.url))
        let now = Date()
        let feeds = absorb(loads, at: now)
        let names = Dictionary(
            active.map { ($0.url.absoluteString, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        let merged = IZCatalogBuilder.build(feeds)
            .replacingSourceNames(names)
        catalog = merged
        lastUpdated = now
        let healthyCount = loads.filter(\.isHealthy).count
        if merged.entries.isEmpty {
            statusMessage = "No reachable source served applications; offline sources were skipped."
        } else {
            statusMessage = "\(merged.entries.count) apps from \(healthyCount) of \(active.count) sources."
        }
    }

    /// Fold one refresh's loads into the health map and the offline cache.
    ///
    /// A load that returned a feed is persisted and reported healthy; a load
    /// that failed falls back to the stored snapshot and is reported
    /// unreachable so the interface never implies a live result it did not get.
    private func absorb(_ loads: [RepositoryFeedService.Load], at now: Date) -> [IZSourceFeed] {
        var feeds: [IZSourceFeed] = []
        for load in loads {
            let key = load.url.absoluteString
            if let feed = load.feed {
                try? snapshots.save(feed: feed, feedURL: load.url, storedAt: now)
                offlineSnapshots[key] = IZCatalogSnapshot(feed: feed, storedAt: now)
                sourceHealth[key] = IZSourceHealth(
                    state: .healthy,
                    detail: "\(feed.apps.count) applications",
                    checkedAt: now
                )
                feeds.append(feed)
            } else if let snapshot = offlineSnapshots[key] {
                sourceHealth[key] = IZSourceHealth(
                    state: .unreachable,
                    detail: "Offline — showing \(snapshot.feed.apps.count) cached app(s)",
                    checkedAt: snapshot.storedAt
                )
                feeds.append(snapshot.feed)
            } else {
                sourceHealth[key] = IZSourceHealth(
                    state: .unreachable,
                    detail: load.failure ?? "No feed",
                    checkedAt: now
                )
            }
        }
        return feeds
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

    /// Import every readable address in one batch, then refresh concurrently.
    /// A dead address stays visible with its health badge instead of blocking
    /// the rest of the import.
    @discardableResult
    func importSources(from data: Data) async -> Int {
        let addresses = Self.addresses(in: data)
        let existing = Set(sources.map { $0.url.absoluteString })
        var seen = existing
        var additions: [IZSavedSource] = []
        for address in addresses {
            guard let url = Self.normalizedURL(address) else { continue }
            guard seen.insert(url.absoluteString).inserted else { continue }
            additions.append(
                IZSavedSource(
                    url: url,
                    name: Self.displayName(remote: nil, url: url)
                )
            )
        }
        guard !additions.isEmpty else { return 0 }
        sources.append(contentsOf: additions)
        persist()
        statusMessage = "Imported \(additions.count) source(s)."
        await refresh()
        return additions.count
    }

    /// Load the starter catalog that ships with the application. Entries are
    /// registered immediately; the first refresh then probes them concurrently.
    func loadStarterSources() async {
        guard sources.isEmpty else { return }
        guard let url = Bundle.main.url(forResource: "default-sources", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let starter = try? JSONDecoder().decode(IZStarterCatalog.self, from: data) else {
            return
        }
        let existing = Set(sources.map { $0.url.absoluteString })
        let additions = starter.sources.compactMap { entry -> IZSavedSource? in
            guard !existing.contains(entry.url.absoluteString) else {
                return nil
            }
            return IZSavedSource(url: entry.url, name: entry.name)
        }
        guard !additions.isEmpty else {
            return
        }
        sources.append(contentsOf: additions)
        persist()
        statusMessage = "Loaded \(additions.count) curated source(s)."
        await refresh()
    }

    // MARK: - Private

    /// Label for a feed, preferring the title it publishes and falling back to
    /// its host so a freshly imported address is still recognizable.
    private static func displayName(remote: String?, url: URL) -> String {
        let title = remote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty {
            return title
        }
        return url.host() ?? url.absoluteString
    }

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
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host() != nil else {
            return nil
        }
        return url
    }
}
