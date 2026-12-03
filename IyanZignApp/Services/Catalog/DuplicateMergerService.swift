//
//  DuplicateMergerService.swift
//  IyanZign
//
//  Collapses duplicate applications from every subscribed feed into one
//  catalog entry per bundle identifier, preserving every source variant.
//

import Foundation

/// Service façade over the catalog merge engine.
enum DuplicateMergerService {
    /// Merge feeds, de-duplicate applications, and order the result.
    static func merge(_ feeds: [IZSourceFeed]) -> IZCatalog {
        IZCatalogBuilder.build(feeds)
    }
}
