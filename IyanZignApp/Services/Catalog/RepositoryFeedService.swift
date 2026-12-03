//
//  RepositoryFeedService.swift
//  IyanZign
//
//  Catalog feeds. Two things live here: a reader that understands every source
//  schema in use, and an actor that fetches, caches, and merges those feeds into
//  one catalog. The reader is deliberately forgiving — a feed that spells a
//  screenshot as a string in one entry and as an object in the next must not
//  cost the user an application.
//

import Foundation
import IyanZignCore

/// Reads a source feed in any of the schemas in circulation.
public enum IZSourceFeedDecoder {
    /// Decode `data` that was served from `feedURL`.
    public static func decode(_ data: Data, feedURL: URL) throws -> IZSourceFeed {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw IZSourceFeedError.malformed("the feed is not a JSON object")
        }
        let name = text(object["name"]) ?? feedURL.host() ?? feedURL.absoluteString
        let source = IZCatalogSource(name: name, feedURL: feedURL)
        let apps = dictionaries(object["apps"]).compactMap { app(in: $0, source: source, base: feedURL) }
        guard !apps.isEmpty || object["apps"] != nil else {
            throw IZSourceFeedError.malformed("the feed lists no applications")
        }
        return IZSourceFeed(
            source: source,
            subtitle: text(object["subtitle"]),
            summary: text(object["description"]) ?? text(object["bio"]),
            iconURL: url(object["iconURL"]) ?? url(object["icon"]),
            headerURL: url(object["headerURL"]) ?? url(object["headerImage"]),
            website: url(object["website"]) ?? url(object["websiteURL"]),
            apps: apps.sorted { newestFirst($0, $1) },
            news: news(object["news"], base: feedURL),
            featuredIdentifiers: featured(object["featuredApps"])
        )
    }

    // MARK: - Applications

    private static func app(in object: [String: Any], source: IZCatalogSource, base: URL) -> IZSourceApp? {
        let bundleIdentifier = text(object["bundleIdentifier"]) ?? text(object["bundleID"])
        let name = text(object["name"]) ?? bundleIdentifier
        guard let name else { return nil }
        let releases = versions(in: object, base: base)
        guard !releases.isEmpty else { return nil }
        let identifier = (bundleIdentifier ?? name).lowercased()
        let shots = screenshots(object["screenshots"], base: base)
        let fallback = shots.isEmpty ? screenshots(object["screenshotURLs"], base: base) : shots
        let details = permissionDetails(object)
        return IZSourceApp(
            id: identifier,
            bundleIdentifier: bundleIdentifier,
            name: name,
            subtitle: text(object["subtitle"]) ?? text(object["tagline"]),
            developer: text(object["developerName"]) ?? text(object["developer"]),
            category: text(object["category"]) ?? text(object["section"]),
            iconURL: url(object["iconURL"]) ?? url(object["icon"]),
            tintColor: text(object["tintColor"]),
            versions: releases,
            screenshots: fallback,
            permissions: details.isEmpty ? permissions(object) : details.map(\.name),
            summary: text(object["description"]) ?? text(object["localizedDescription"]),
            source: source,
            permissionDetails: details,
            minimumOSVersion: text(object["minOSVersion"]) ?? text(object["minimumOSVersion"])
        )
    }

    private static func newestFirst(_ lhs: IZSourceApp, _ rhs: IZSourceApp) -> Bool {
        let left = lhs.latestVersion?.date ?? .distantPast
        let right = rhs.latestVersion?.date ?? .distantPast
        return left == right ? lhs.name < rhs.name : left > right
    }

    private static func versions(in object: [String: Any], base: URL) -> [IZSourceVersion] {
        var releases = dictionaries(object["versions"]).compactMap { version(in: $0, base: base) }
        if releases.isEmpty, let single = version(in: object, base: base) {
            releases = [single]
        }
        return releases.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private static func version(in object: [String: Any], base: URL) -> IZSourceVersion? {
        guard let link = text(object["downloadURL"]) ?? text(object["download"]),
              let downloadURL = url(link, relativeTo: base) else {
            return nil
        }
        let label = text(object["version"]) ?? text(object["versionNumber"]) ?? text(object["marketingVersion"])
        return IZSourceVersion(
            version: label ?? "unknown",
            date: date(object["date"]) ?? date(object["versionDate"]) ?? date(object["updatedAt"]),
            downloadURL: downloadURL,
            sizeInBytes: integer(object["size"]) ?? integer(object["downloadSize"]),
            minimumOSVersion: text(object["minOSVersion"]) ?? text(object["minimumOSVersion"]),
            notes: text(object["localizedDescription"]) ?? text(object["versionDescription"]),
            buildVersion: text(object["buildVersion"]) ?? text(object["build"]) ?? text(object["version"]),
            targetBundleIdentifier: text(object["targetBundleIdentifier"])
                ?? text(object["bundleIdentifier"])
                ?? text(object["bundleID"]),
            sha256: text(object["sha256"])
        )
    }

    // MARK: - Screenshots

    private static func screenshots(_ value: Any?, base: URL) -> [URL] {
        guard let value else { return [] }
        if let container = value as? [String: Any] {
            return ["iphone", "ipad", "appleTV"].flatMap { screenshots(container[$0], base: base) }
        }
        if let list = value as? [Any] {
            return list.compactMap { element in
                url(text(element) ?? text((element as? [String: Any])?["url"])
                    ?? text((element as? [String: Any])?["imageURL"])
                    ?? text((element as? [String: Any])?["src"]), relativeTo: base)
            }
        }
        return []
    }

    // MARK: - Permissions and news

    private static func permissionDetails(_ object: [String: Any]) -> [IZAppPermission] {
        if let dictionary = object["appPermissions"] as? [String: Any] {
            return dictionary.keys.sorted().map { key in
                let value = dictionary[key]
                let reason = text(value)
                    ?? text((value as? [String: Any])?["usageDescription"])
                    ?? text((value as? [String: Any])?["reason"])
                    ?? text((value as? [String: Any])?["description"])
                return IZAppPermission(key: key, name: permissionName(key), reason: reason)
            }
        }
        return dictionaries(object["permissions"]).compactMap { entry in
            guard let rawName = text(entry["name"]) ?? text(entry["type"]) else {
                return nil
            }
            let key = text(entry["key"]) ?? rawName
            return IZAppPermission(
                key: key,
                name: permissionName(rawName),
                reason: text(entry["usageDescription"])
                    ?? text(entry["reason"])
                    ?? text(entry["description"])
            )
        }
    }

    private static func permissions(_ object: [String: Any]) -> [String] {
        if let dictionary = object["appPermissions"] as? [String: Any] {
            return dictionary.keys.sorted().map(permissionName)
        }
        return dictionaries(object["permissions"]).compactMap { entry in
            text(entry["name"]) ?? text(entry["type"]).map(permissionName)
        }
    }

    private static func permissionName(_ key: String) -> String {
        let trimmed = key.hasPrefix("com.apple.") ? String(key.dropFirst("com.apple.".count)) : key
        return trimmed
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    private static func news(_ value: Any?, base: URL) -> [IZSourceNews] {
        dictionaries(value).enumerated().compactMap { index, entry in
            guard let title = text(entry["title"]) else { return nil }
            return IZSourceNews(
                id: text(entry["identifier"]) ?? text(entry["id"]) ?? "news-\(index)",
                title: title,
                caption: text(entry["caption"]) ?? text(entry["body"]),
                date: date(entry["date"]),
                imageURL: url(text(entry["image"]) ?? text(entry["imageURL"]), relativeTo: base),
                tintColor: text(entry["tintColor"])
            )
        }
        .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private static func featured(_ value: Any?) -> [String] {
        guard let list = value as? [Any] else { return [] }
        return list.compactMap { text($0) ?? text(($0 as? [String: Any])?["id"]) }
    }

    // MARK: - Primitive readers

    private static func text(_ value: Any?) -> String? {
        switch value {
        case let value as String:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let value as NSNumber:
            return value.stringValue
        default:
            return nil
        }
    }

    private static func integer(_ value: Any?) -> Int64? {
        switch value {
        case let value as NSNumber:
            return value.int64Value
        case let value as String:
            return Int64(value)
        default:
            return nil
        }
    }

    private static func url(_ value: Any?, relativeTo base: URL? = nil) -> URL? {
        guard let raw = text(value) else { return nil }
        if let absolute = URL(string: raw), absolute.scheme != nil {
            return absolute
        }
        guard let base else { return nil }
        return URL(string: raw, relativeTo: base)?.absoluteURL
    }

    private static func dictionaries(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func date(_ value: Any?) -> Date? {
        if let number = value as? NSNumber, number.doubleValue > 100_000 {
            return Date(timeIntervalSince1970: number.doubleValue)
        }
        guard let raw = text(value) else { return nil }
        return IZFeedDate.parse(raw)
    }
}

/// Dates in a feed, in the formats feeds actually use.
enum IZFeedDate {
    /// Formats tried in order. A formatter is built per call because a cached
    /// one would be shared mutable state.
    private static let patterns = [
        "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd"
    ]

    /// Parse `raw`, trying every format before giving up.
    static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let date = ISO8601DateFormatter().date(from: trimmed) {
            return date
        }
        for pattern in patterns {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = pattern
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }
}

/// Failures the feed reader reports.
public enum IZSourceFeedError: Error, Sendable, Equatable {
    /// The payload is not a feed this reader understands.
    case malformed(String)
    /// The server answered, but not with a usable feed.
    case transport(String)
    /// Too many consecutive failures; the source is skipped until it recovers.
    case suspended(String)
}

/// Fetches, caches, and merges catalog feeds.
public actor RepositoryFeedService {
    /// Outcome of reading one source.
    public struct Load: Sendable, Equatable {
        /// Feed that was read.
        public let url: URL
        /// Parsed feed, when the read succeeded.
        public let feed: IZSourceFeed?
        /// Reason the read failed, when it did.
        public let failure: String?

        /// Whether the source answered with a usable feed.
        public var isHealthy: Bool {
            feed != nil
        }
    }

    private struct Cached: Sendable {
        let feed: IZSourceFeed
        let storedAt: Date
    }

    private let session: URLSession
    private var cache: [String: Cached] = [:]
    private var failures: [String: Int] = [:]

    /// Consecutive failures after which a source is left alone.
    public static let suspensionThreshold = 3
    /// Age after which a cached feed is fetched again.
    public static let defaultMaximumAge: TimeInterval = 300

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Read one source, using the cache while it is fresh.
    public func load(_ url: URL, maximumAge: TimeInterval = defaultMaximumAge) async -> Load {
        let key = url.absoluteString
        if failures[key, default: 0] >= Self.suspensionThreshold, cache[key] == nil {
            return Load(url: url, feed: nil, failure: "the source failed repeatedly and is paused")
        }
        if let cached = cache[key], Date().timeIntervalSince(cached.storedAt) < maximumAge {
            return Load(url: url, feed: cached.feed, failure: nil)
        }
        do {
            let feed = try await fetch(url)
            cache[key] = Cached(feed: feed, storedAt: Date())
            failures[key] = 0
            return Load(url: url, feed: feed, failure: nil)
        } catch {
            failures[key, default: 0] += 1
            return Load(url: url, feed: cache[key]?.feed, failure: IZDiagnostics.describe(error))
        }
    }

    /// Read every source concurrently and return every outcome. A failed source is
    /// reported only in its own value, so one dead address never blocks the rest.
    public func loads(for urls: [URL]) async -> [Load] {
        guard !urls.isEmpty else { return [] }
        var loads: [Load] = []
        await withTaskGroup(of: Load.self) { group in
            for url in urls {
                group.addTask {
                    await self.load(url)
                }
            }
            for await load in group {
                loads.append(load)
            }
        }
        return loads
    }

    /// Read every source concurrently and merge the results.
    public func catalog(for urls: [URL]) async -> IZCatalog {
        IZCatalogBuilder.build(await loads(for: urls).compactMap(\.feed))
    }

    /// Whether a source is currently answering.
    public func isHealthy(_ url: URL) async -> Bool {
        await load(url).isHealthy
    }

    /// Forget every cached feed, keeping the failure counters.
    public func invalidate() {
        cache.removeAll()
    }

    /// Forget the failure counters, so paused sources are tried again.
    public func resumePausedSources() {
        failures.removeAll()
    }

    // MARK: - Private

    private func fetch(_ url: URL) async throws -> IZSourceFeed {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw IZSourceFeedError.transport("the source did not answer with HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw IZSourceFeedError.transport("the source answered \(http.statusCode)")
        }
        guard data.count < 32 * 1024 * 1024 else {
            throw IZSourceFeedError.malformed("the feed is larger than the reader accepts")
        }
        return try IZSourceFeedDecoder.decode(data, feedURL: url)
    }
}

/// Merges feeds into one catalog, collapsing applications carried by more than
/// one source into a single entry.
public enum IZCatalogBuilder {
    /// Merge `feeds` into one catalog.
    public static func build(_ feeds: [IZSourceFeed]) -> IZCatalog {
        var order: [String] = []
        var grouped: [String: [IZSourceApp]] = [:]
        for feed in feeds {
            for app in feed.apps {
                let key = mergeKey(app)
                if grouped[key] == nil {
                    order.append(key)
                }
                grouped[key, default: []].append(app)
            }
        }
        let entries = order.compactMap { key -> IZCatalogEntry? in
            guard let copies = grouped[key], let primary = preferred(copies) else { return nil }
            let sources = unique(copies.map(\.source))
            let shots = uniqueURLs(copies.flatMap(\.screenshots))
            return IZCatalogEntry(app: primary, sources: sources, screenshots: shots, variants: copies)
        }
        .sorted { left, right in
            let leftDate = left.app.latestVersion?.date ?? .distantPast
            let rightDate = right.app.latestVersion?.date ?? .distantPast
            return leftDate == rightDate ? left.app.name < right.app.name : leftDate > rightDate
        }
        let news = feeds.flatMap(\.news).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return IZCatalog(entries: entries, sources: unique(feeds.map(\.source)), news: news)
    }

    private static func mergeKey(_ app: IZSourceApp) -> String {
        if let bundle = app.bundleIdentifier?.lowercased(), !bundle.isEmpty {
            return bundle
        }
        return app.name.lowercased()
    }

    private static func preferred(_ copies: [IZSourceApp]) -> IZSourceApp? {
        copies.max { left, right in
            (left.latestVersion?.date ?? .distantPast) < (right.latestVersion?.date ?? .distantPast)
        }
    }

    private static func unique(_ sources: [IZCatalogSource]) -> [IZCatalogSource] {
        var seen: Set<String> = []
        return sources.filter { seen.insert($0.id).inserted }
    }

    private static func uniqueURLs(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        return urls.filter { seen.insert($0.absoluteString).inserted }
    }
}
