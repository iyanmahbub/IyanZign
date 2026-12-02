//
//  RepositoryModels.swift
//  IyanZign
//
//  Catalog values. A source feed is JSON written by many different tools, so the
//  reader accepts every shape the field is known to take instead of demanding
//  one: a version list or a single version, screenshots as strings, objects, or
//  split by device, and permissions as a dictionary or as a list. Nothing here
//  throws away an application just because one optional field is unusual.
//

import Foundation

/// One catalog source: the feed and the name it presented.
public struct IZCatalogSource: Sendable, Equatable, Hashable, Identifiable {
    /// Identifier of the feed.
    public let id: String
    /// Display name the feed gave itself.
    public let name: String
    /// Where the feed was read from.
    public let feedURL: URL

    public init(name: String, feedURL: URL) {
        self.name = name
        self.feedURL = feedURL
        self.id = feedURL.absoluteString
    }
}

/// One downloadable release of an application.
public struct IZSourceVersion: Sendable, Equatable {
    /// Version string as the source wrote it.
    public let version: String
    /// Moment the release was published, when the source says.
    public let date: Date?
    /// Package the release serves.
    public let downloadURL: URL
    /// Size of the package in bytes, when the source says.
    public let sizeInBytes: Int64?
    /// Lowest operating system the release supports.
    public let minimumOSVersion: String?
    /// Release notes.
    public let notes: String?

    public init(
        version: String,
        date: Date? = nil,
        downloadURL: URL,
        sizeInBytes: Int64? = nil,
        minimumOSVersion: String? = nil,
        notes: String? = nil
    ) {
        self.version = version
        self.date = date
        self.downloadURL = downloadURL
        self.sizeInBytes = sizeInBytes
        self.minimumOSVersion = minimumOSVersion
        self.notes = notes
    }
}

/// One application in a source feed.
public struct IZSourceApp: Sendable, Equatable, Identifiable {
    /// Stable identifier, derived from the bundle identifier when there is one.
    public let id: String
    /// Bundle identifier the package carries.
    public let bundleIdentifier: String?
    /// Name shown in the catalog.
    public let name: String
    /// One-line summary.
    public let subtitle: String?
    /// Developer or team that publishes the application.
    public let developer: String?
    /// Category string exactly as the source wrote it.
    public let category: String?
    /// Icon the source advertises.
    public let iconURL: URL?
    /// Tint the source advertises, as `#RRGGBB`.
    public let tintColor: String?
    /// Releases, newest first.
    public let versions: [IZSourceVersion]
    /// Screenshot URLs in reading order.
    public let screenshots: [URL]
    /// Human-readable permission names.
    public let permissions: [String]
    /// Full description.
    public let summary: String?
    /// Source that served the application.
    public let source: IZCatalogSource

    public init(
        id: String,
        bundleIdentifier: String? = nil,
        name: String,
        subtitle: String? = nil,
        developer: String? = nil,
        category: String? = nil,
        iconURL: URL? = nil,
        tintColor: String? = nil,
        versions: [IZSourceVersion] = [],
        screenshots: [URL] = [],
        permissions: [String] = [],
        summary: String? = nil,
        source: IZCatalogSource
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.subtitle = subtitle
        self.developer = developer
        self.category = category
        self.iconURL = iconURL
        self.tintColor = tintColor
        self.versions = versions
        self.screenshots = screenshots
        self.permissions = permissions
        self.summary = summary
        self.source = source
    }

    /// Newest release the source serves.
    public var latestVersion: IZSourceVersion? {
        versions.first
    }

    /// Category the interface groups the application under.
    public var catalogCategory: IZCatalogCategory {
        IZCatalogCategory(category: category)
    }

    /// Filename a download would carry.
    public var packageName: String {
        let base = bundleIdentifier ?? name
        return "\(base.replacingOccurrences(of: "/", with: "-")).ipa"
    }
}

/// One news item a source publishes.
public struct IZSourceNews: Sendable, Equatable, Identifiable {
    /// Identifier the source uses.
    public let id: String
    /// Headline.
    public let title: String
    /// Body of the item.
    public let caption: String?
    /// Moment the item was published.
    public let date: Date?
    /// Banner image.
    public let imageURL: URL?
    /// Tint the source advertises.
    public let tintColor: String?

    public init(
        id: String,
        title: String,
        caption: String? = nil,
        date: Date? = nil,
        imageURL: URL? = nil,
        tintColor: String? = nil
    ) {
        self.id = id
        self.title = title
        self.caption = caption
        self.date = date
        self.imageURL = imageURL
        self.tintColor = tintColor
    }
}

/// Everything one feed carries.
public struct IZSourceFeed: Sendable, Equatable {
    /// Source description.
    public let source: IZCatalogSource
    /// One-line summary of the source itself.
    public let subtitle: String?
    /// Long description of the source.
    public let summary: String?
    /// Source icon.
    public let iconURL: URL?
    /// Source banner.
    public let headerURL: URL?
    /// Source website.
    public let website: URL?
    /// Applications, newest first.
    public let apps: [IZSourceApp]
    /// News items, newest first.
    public let news: [IZSourceNews]
    /// Identifiers the source marks as featured.
    public let featuredIdentifiers: [String]

    public init(
        source: IZCatalogSource,
        subtitle: String? = nil,
        summary: String? = nil,
        iconURL: URL? = nil,
        headerURL: URL? = nil,
        website: URL? = nil,
        apps: [IZSourceApp] = [],
        news: [IZSourceNews] = [],
        featuredIdentifiers: [String] = []
    ) {
        self.source = source
        self.subtitle = subtitle
        self.summary = summary
        self.iconURL = iconURL
        self.headerURL = headerURL
        self.website = website
        self.apps = apps
        self.news = news
        self.featuredIdentifiers = featuredIdentifiers
    }

    /// Applications the source features, falling back to the newest entries.
    public var featuredApps: [IZSourceApp] {
        let featured = apps.filter { featuredIdentifiers.contains($0.id) }
        return featured.isEmpty ? Array(apps.prefix(8)) : featured
    }
}

/// Category the catalog groups applications under.
public enum IZCatalogCategory: String, Sendable, CaseIterable, Identifiable {
    case all
    case social
    case media
    case games
    case utilities
    case developer

    /// Title shown in the filter bar.
    public var title: String {
        switch self {
        case .all: return "All"
        case .social: return "Social"
        case .media: return "Media"
        case .games: return "Gaming & Emulators"
        case .utilities: return "Utilities"
        case .developer: return "Developer Tools"
        }
    }

    /// Identifier used in code and in deep links.
    public var id: String {
        rawValue
    }

    /// Map a feed category string onto a filter.
    public init(category: String?) {
        let value = (category ?? "").lowercased()
        if value.contains("social") || value.contains("communication") || value.contains("messag") {
            self = .social
        } else if value.contains("game") || value.contains("emulat") || value.contains("entertain") {
            self = .games
        } else if value.contains("developer") || value.contains("tool") || value.contains("utilit") {
            self = value.contains("developer") ? .developer : .utilities
        } else if value.contains("media") || value.contains("photo") || value.contains("video")
            || value.contains("music") || value.contains("news") {
            self = .media
        } else if value.isEmpty {
            self = .all
        } else {
            self = .utilities
        }
    }
}

/// One application after every source that carries it has been merged in.
public struct IZCatalogEntry: Sendable, Equatable, Identifiable {
    /// Stable identifier shared by every copy of the application.
    public let id: String
    /// The release the catalog prefers: the newest one across the sources.
    public let app: IZSourceApp
    /// Every source that carries the application, primary first.
    public let sources: [IZCatalogSource]
    /// Screenshots from every source, de-duplicated, primary first.
    public let screenshots: [URL]

    public init(app: IZSourceApp, sources: [IZCatalogSource], screenshots: [URL]) {
        self.app = app
        self.sources = sources
        self.screenshots = screenshots
        self.id = app.id
    }

    /// Whether more than one source carries the application.
    public var isAvailableFromMultipleSources: Bool {
        sources.count > 1
    }

    /// Label the catalog shows under the name.
    public var sourceLabel: String {
        switch sources.count {
        case 0: return app.source.name
        case 1: return app.source.name
        default: return "Available from \(sources.count) sources"
        }
    }
}

/// Merged view of every feed the application knows about.
public struct IZCatalog: Sendable, Equatable {
    /// Entries, newest release first.
    public let entries: [IZCatalogEntry]
    /// Feeds that contributed at least one application.
    public let sources: [IZCatalogSource]
    /// News from every source, newest first.
    public let news: [IZSourceNews]

    /// An empty catalog, used before the first fetch completes.
    public static let empty = IZCatalog(entries: [], sources: [], news: [])

    public init(entries: [IZCatalogEntry], sources: [IZCatalogSource], news: [IZSourceNews]) {
        self.entries = entries
        self.sources = sources
        self.news = news
    }

    /// Entries in `category`.
    public func entries(in category: IZCatalogCategory) -> [IZCatalogEntry] {
        guard category != .all else { return entries }
        return entries.filter { $0.app.catalogCategory == category }
    }

    /// Entries whose name, developer, or identifier matches `query`.
    public func search(_ query: String) -> [IZCatalogEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in
            let app = entry.app
            let haystack = [app.name, app.subtitle ?? "", app.developer ?? "", app.bundleIdentifier ?? ""]
                .joined(separator: " ")
                .lowercased()
            return haystack.contains(needle)
        }
    }

    /// Applications released or updated within `days`.
    public func recentlyUpdated(days: Int = 14, now: Date = Date()) -> [IZCatalogEntry] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return entries.filter { entry in
            guard let date = entry.app.latestVersion?.date else { return false }
            return date >= cutoff
        }
    }
}
