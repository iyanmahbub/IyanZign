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
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            index.indexSearchableItems(items) { _ in }
        }
    }

    static func removeAll() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in }
    }
}
