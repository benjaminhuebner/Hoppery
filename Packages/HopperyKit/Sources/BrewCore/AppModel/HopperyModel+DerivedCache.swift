//
//  HopperyModel+DerivedCache.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

import Foundation

/// Results of catalog queries that walk thousands of apps (`newApps`, `categories`, `appCount`, `apps(in:)`), kept
/// until the catalog or what's visible changes: views call them from their bodies, and recomputing them on every pass
/// caused visible stutters.
struct DerivedCache {
    struct Key: Hashable {
        /// Changes with every new snapshot (`HopperyModel.snapshot`'s didSet), also one with the same date.
        let revision: Int
        let showsCommandLineTools: Bool
    }

    var key: Key?
    var values: [String: Any] = [:]
}

extension HopperyModel {
    /// The value for `name` in the current catalog, made once by `make`. Reads the catalog and the command line
    /// setting, so a view that asks stays subscribed to them.
    func derived<T>(_ name: String, _ make: () -> T) -> T {
        // Subscribes to `snapshot`; the revision tells a new snapshot apart, also one with the same date.
        _ = snapshot.generatedAt
        let key = DerivedCache.Key(revision: snapshotRevision, showsCommandLineTools: preferences.showCommandLineTools)
        if derivedCache.key != key {
            derivedCache = DerivedCache(key: key)
        }
        if let value = derivedCache.values[name] as? T { return value }
        let value = make()
        derivedCache.values[name] = value
        return value
    }
}
