//
//  CatalogStore.swift
//  IyanZign
//
//  Local persistence for subscribed catalog sources. The store is a value
//  type with an explicit file location so tests can point it at a temporary
//  directory.
//

import Foundation

struct CatalogStore: Sendable {
    let fileURL: URL

    init(fileURL: URL = IZAppPaths.containerRoot.appendingPathComponent("catalog-sources.json")) {
        self.fileURL = fileURL
    }

    func load() throws -> [IZSavedSource] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([IZSavedSource].self, from: data)
    }

    func save(_ sources: [IZSavedSource]) throws {
        let data = try JSONEncoder().encode(sources)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }
}
