//
//  CatalogStamp.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.08.26.
//

import BrewCore
import Foundation

/// Identifies one version of the visible catalog. The merger stamps every snapshot with a fresh `generatedAt`,
/// and visibility also depends on the command line setting, so together they key cached, derived lists.
nonisolated struct CatalogStamp: Hashable, Sendable {
    let generatedAt: Date
    let appCount: Int
    let showsCommandLine: Bool

    @MainActor
    init(_ model: HopperyModel) {
        generatedAt = model.snapshot.generatedAt
        appCount = model.snapshot.apps.count
        showsCommandLine = model.preferences.showCommandLineTools
    }
}

/// Keeps one derived value for one key (a list per catalog version), so a view body builds it once instead of on
/// every pass. Compute the key in `body` every time: reading it keeps the view subscribed to what the key reads.
///
/// ```swift
/// @State private var newApps = Memo<CatalogStamp, [CatalogApp]>()
/// let apps = newApps(CatalogStamp(model)) { model.newApps(limit: 5) }
/// ```
@MainActor
final class Memo<Key: Equatable, Value> {
    private var entry: (key: Key, value: Value)?

    func callAsFunction(_ key: Key, _ compute: () -> Value) -> Value {
        if let entry, entry.key == key { return entry.value }
        let value = compute()
        entry = (key, value)
        return value
    }
}
