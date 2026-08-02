//
//  CatalogSorting.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.08.26.
//

import BrewCore
import Foundation

/// Sorting for long lists (whole categories, a package manager's catalog), run off the main actor.
nonisolated enum CatalogSorting {
    /// Finder-style name order ("App 2" before "App 10"); ties broken by id so the order is stable.
    @concurrent
    static func byName(_ apps: [CatalogApp]) async -> [CatalogApp] {
        apps.sorted { lhs, rhs in
            switch lhs.name.localizedStandardCompare(rhs.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: lhs.id < rhs.id
            }
        }
    }
}
