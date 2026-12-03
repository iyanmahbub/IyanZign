//
//  ContainerRegistryStore.swift
//  IyanZign
//
//  Persistence for the virtual container registry. The runtime remains the
//  owner of actual bundle operations; this store records their metadata.
//

import Foundation
import IyanZignCore

struct ContainerRegistryStore: Sendable {
    let fileURL: URL

    init(fileURL: URL = IZAppPaths.containerRoot.appendingPathComponent("container-registry.json")) {
        self.fileURL = fileURL
    }

    func load() throws -> [IZVirtualApp] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([IZVirtualApp].self, from: data)
    }

    func save(_ applications: [IZVirtualApp]) throws {
        let data = try JSONEncoder().encode(applications)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }
}
