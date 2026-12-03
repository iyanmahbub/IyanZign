//
//  IZSpotlightIndexer.swift
//  IyanZign
//
//  Indexes virtual applications in system search. Reindexing replaces the
//  product's domain, so removed containers do not leave stale results behind.
//

import CoreSpotlight
import Foundation
import IyanZignCore
import UniformTypeIdentifiers

@MainActor
enum IZSpotlightIndexer {
    private static let domain = "com.iyanzign.virtual-apps"

    static func index(_ applications: [IZVirtualApp]) {
        let items = applications.map { app -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .application)
            attributes.title = app.displayName
            attributes.contentDescription = "\(app.bundleIdentifier) · \(app.sourceBundleIdentifier)"
            attributes.keywords = [app.displayName, app.bundleIdentifier, app.sourceBundleIdentifier]
            return CSSearchableItem(
                uniqueIdentifier: app.id.uuidString,
                domainIdentifier: domain,
                attributeSet: attributes
            )
        }
        let index = CSSearchableIndex.default()
        Task { @MainActor in
            do {
                try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                try await index.indexSearchableItems(items)
            } catch {
                // Search indexing is best-effort; the library remains usable.
            }
        }
    }

    static func removeAll() {
        let index = CSSearchableIndex.default()
        Task { @MainActor in
            try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
        }
    }
}
