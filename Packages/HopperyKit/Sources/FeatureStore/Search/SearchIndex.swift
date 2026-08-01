//
//  SearchIndex.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import Foundation

/// A search index over the visible catalog that answers queries off the main actor. Folding every app name for every
/// query is slow for a full Homebrew catalog, so the index folds the names once per catalog version.
nonisolated struct SearchIndex: Sendable {
    private struct Entry: Sendable {
        let app: CatalogApp
        let name: String
        let token: String
        let words: [Substring]
    }

    let stamp: CatalogStamp
    private let entries: [Entry]
    private let categories: [CategoryMatch]
    /// Every app's `installs30d` by its side of the store (`CatalogApp.listedKind`), ascending. Popularity is the
    /// share of its own side an app beats: command line tools have about ten times the installs of apps, and raw
    /// counts would fill the first results with tools.
    private let installs: [PackageKind: [Int]]

    /// Folds the names of `apps` (already filtered to visible apps) and measures each kind's popularity off the main
    /// actor.
    @concurrent
    static func build(apps: [CatalogApp], categories: [CategoryMatch], stamp: CatalogStamp) async -> SearchIndex {
        let entries = apps.map { app in
            let name = SpellingMatcher.fold(app.name)
            return Entry(app: app, name: name, token: app.token, words: name.split(separator: " "))
        }
        let installs = Dictionary(grouping: apps, by: \.listedKind).mapValues { $0.map { $0.installs30d ?? 0 }.sorted() }
        return SearchIndex(stamp: stamp, entries: entries, categories: categories, installs: installs)
    }

    /// The share (0…1) of `installs` (ascending) below `value`: where an app with that many installs stands in its
    /// kind.
    private static func share(below value: Double, in installs: [Int]) -> Double {
        guard !installs.isEmpty else { return 0 }
        var low = 0, high = installs.count
        while low < high {
            let mid = (low + high) / 2
            if Double(installs[mid]) < value { low = mid + 1 } else { high = mid }
        }
        return Double(low) / Double(installs.count)
    }

    /// Runs a query: matching apps, matching categories, and a "Did you mean" app when nothing matched: the app
    /// whose name is the fewest typing mistakes away (`SpellingMatcher`), never a hit inside a word.
    @concurrent
    func lookup(_ query: String, scope: SearchScope, limit: Int) async -> SearchLookup {
        let apps = search(query, scope: scope, limit: limit)
        let categories = categories(matching: query, scope: scope)
        var suggestion: CatalogApp?
        if apps.isEmpty && categories.isEmpty, !Task.isCancelled, let matcher = SpellingMatcher(query: query) {
            suggestion = matcher.bestMatch(
                in: entries.lazy.filter { scope.includes($0.app.listedKind) }
                    .map { (app: $0.app, name: $0.name, token: $0.token) }
            )
        }
        return SearchLookup(apps: apps, categories: categories, suggestion: suggestion)
    }

    /// Ranks the matches in bands: the exact name or token first; then every strong match (the name, the token or a
    /// word of the name starts with the query, or the app is in a category the query names) by popularity within its
    /// kind, a name prefix counting three times, a word prefix twice; then names that merely contain the query; then
    /// apps whose search text has every word. Deprecated apps and cask channel variants rank lower.
    private func search(_ query: String, scope: SearchScope, limit: Int) -> [CatalogApp] {
        let needle = SpellingMatcher.fold(query)
        guard !needle.isEmpty, limit > 0 else { return [] }
        let terms = needle.split(separator: " ")
        let namedCategories = Set(categories(matching: query, scope: scope).map(\.category))

        var scored: [(entry: Entry, score: Int, weight: Double)] = []
        for (offset, entry) in entries.enumerated() {
            if offset & 0xFFF == 0, Task.isCancelled { return [] }
            guard scope.includes(entry.app.listedKind) else { continue }
            let token = entry.token
            var score: Int
            var boost = 1.0
            if entry.name == needle || token == needle { score = 1000 }
            else if entry.name.hasPrefix(needle) || token.hasPrefix(needle) { score = 600; boost = 3 }
            else if entry.words.contains(where: { $0.hasPrefix(needle) }) { score = 600; boost = 2 }
            else if !namedCategories.isEmpty, entry.app.categories.contains(where: namedCategories.contains) {
                score = 600
            }
            else if entry.name.contains(needle) || token.contains(needle) { score = 450 }
            else if terms.allSatisfy({ entry.app.searchText.contains($0) }) { score = 200 }
            else { continue }
            if entry.app.isDeprecated { score -= 150 }
            // Cask channel variants (`ghostty@tip`) rank below the main app unless the query names them.
            // Versioned formulae (`python@3.13`) are often the main package, so they keep their score.
            if entry.app.isChannelVariant, !needle.contains("@") { score -= 120 }
            // One install so an app nobody installed yet still sorts by its kind of match. Measured against its own
            // kind (the share of it this many installs beats), so the best casks and the best formulae interleave;
            // within a kind the order is the same as by installs.
            let boosted = Double((entry.app.installs30d ?? 0) + 1) * boost
            let weight = Self.share(below: boosted, in: installs[entry.app.listedKind] ?? [])
            scored.append((entry, score, weight))
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            return lhs.entry.name < rhs.entry.name
        }
        return scored.prefix(limit).map(\.entry.app)
    }

    /// Categories whose title (or identifier) contains the query, limited to the scope.
    private func categories(matching query: String, scope: SearchScope) -> [CategoryMatch] {
        let needle = SpellingMatcher.fold(query)
        guard needle.count >= 2 else { return [] }
        return categories.filter { match in
            scope.includes(match.kind)
                && (SpellingMatcher.fold(match.category.title).contains(needle) || match.category.rawValue.contains(needle))
        }
    }
}

nonisolated struct SearchLookup: Sendable {
    let apps: [CatalogApp]
    let categories: [CategoryMatch]
    let suggestion: CatalogApp?
}

/// Keeps one index for the current catalog version, so starting a new search doesn't rebuild it.
@MainActor
enum SearchIndexCache {
    private static var current: SearchIndex?
    private static var pending: (stamp: CatalogStamp, task: Task<SearchIndex, Never>)?

    static func index(for model: HopperyModel) async -> SearchIndex {
        let stamp = CatalogStamp(model)
        if let current, current.stamp == stamp { return current }
        if let pending, pending.stamp == stamp { return await pending.task.value }

        // Visibility and category counts need the model, so they're gathered here; folding happens off the main actor.
        let apps = model.snapshot.apps.values.filter { model.isVisible($0) }
        let categories = CategoryMatch.all(in: model)
        let task = Task { await SearchIndex.build(apps: apps, categories: categories, stamp: stamp) }
        pending = (stamp, task)
        let index = await task.value
        if pending?.stamp == stamp { pending = nil }
        current = index
        return index
    }
}
