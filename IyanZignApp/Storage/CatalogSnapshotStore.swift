//
//  CatalogSnapshotStore.swift
//  IyanZign
//
//  Offline source snapshots. A successful feed is encoded immediately; when a
//  later refresh cannot reach the network, the source still renders its last
//  complete catalog and the health row explains that it is cached.
//

import Foundation
import IyanZignCore

struct IZCatalogSnapshot: Codable, Sendable {
    let feed: IZSourceFeed
    let storedAt: Date
}

struct CatalogSnapshotStore: Sendable {
    let directory: URL

    init(directory: URL = IZAppPaths.containerRoot.appendingPathComponent("CatalogSnapshots", isDirectory: true)) {
        self.directory = directory
    }

    func load(feedURL: URL) -> IZCatalogSnapshot? {
        let url = fileURL(for: feedURL)
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(IZCatalogSnapshot.self, from: data)
    }

    func loadAll(for sources: [IZSavedSource]) -> [String: IZCatalogSnapshot] {
        var snapshots: [String: IZCatalogSnapshot] = [:]
        for source in sources {
            if let snapshot = load(feedURL: source.url) {
                snapshots[source.url.absoluteString] = snapshot
            }
        }
        return snapshots
    }

    func save(feed: IZSourceFeed, feedURL: URL, storedAt: Date = Date()) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(IZCatalogSnapshot(feed: feed, storedAt: storedAt))
        try data.write(to: fileURL(for: feedURL), options: .atomic)
    }

    func remove(feedURL: URL) {
        try? FileManager.default.removeItem(at: fileURL(for: feedURL))
    }

    private func fileURL(for feedURL: URL) -> URL {
        let digest = IZDigest.hexadecimal(IZDigest.hash(Data(feedURL.absoluteString.utf8), algorithm: .sha256))
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }
}
