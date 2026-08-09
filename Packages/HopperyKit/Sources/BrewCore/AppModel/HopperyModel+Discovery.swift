//
//  HopperyModel+Discovery.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

import Foundation

/// Read-only queries over the catalog snapshot used by the store pages.
///
/// Cask channel variants (`firefox@nightly`, `anytype@alpha`, `CatalogApp.isChannelVariant`) stay out of the
/// curated lists (recommendations, Just Added, a category's top apps): they'd crowd out the apps themselves, and most
/// have no icon. Search, the charts and a category's full list still have them.
extension HopperyModel {
    // MARK: Popularity

    /// Visible Mac apps sorted by 30-day installs, without channel variants.
    private func popularApps(limit: Int) -> [CatalogApp] {
        var result: [CatalogApp] = []
        for id in popularityOrder {
            guard let app = snapshot.apps[id], isVisible(app), !app.isCommandLine, !app.isDeprecated,
                  !app.isChannelVariant else { continue }
            result.append(app)
            if result.count >= limit { break }
        }
        return result
    }

    /// Ranked chart entries resolved to visible apps.
    /// - Parameter allowsFallback: when the period's table didn't load, rank the last 30 days instead (the full chart
    ///   says so). False returns nothing for a missing period, for a view that names the period itself.
    public func chart(
        _ kind: ChartKind, period: ChartPeriod = .days30, limit: Int = 100, allowsFallback: Bool = true
    ) -> [ChartEntry] {
        let table = snapshot.analytics[kind]?[period]
        let entries = table ?? (allowsFallback ? snapshot.analytics[kind]?[.days30] : nil) ?? []
        var result: [ChartEntry] = []
        for entry in entries {
            guard let app = snapshot.app(entry.id), isVisible(app), app.listedKind == kind.packageKind else { continue }
            result.append(ChartEntry(app: app, rank: result.count + 1, count: entry.count, growth: entry.growth))
            if result.count >= limit { break }
        }
        return result
    }

    // MARK: Categories

    /// The categories that hold visible packages of one side of the store (`CatalogApp.listedKind`), in display
    /// order.
    public func categories(of kind: PackageKind = .cask) -> [AppCategory] {
        derived("categories:\(kind.rawValue)") { makeCategories(of: kind) }
    }

    private func makeCategories(of kind: PackageKind) -> [AppCategory] {
        let base = kind == .formula ? AppCategory.toolCategories : AppCategory.appCategories
        func holdsVisible(_ category: AppCategory) -> Bool {
            (snapshot.categoryIndex[category] ?? []).contains { id in
                guard let app = snapshot.apps[id] else { return false }
                return app.listedKind == kind && isVisible(app)
            }
        }
        let extra = Set(snapshot.categoryIndex.keys).subtracting(base).filter(holdsVisible)
        return base.filter(holdsVisible) + extra.sorted { $0.title < $1.title }
    }

    /// What the category holds on one side of the store and is visible, most installed first.
    /// - Parameters:
    ///   - limit: at most this many.
    ///   - includingVariants: also the cask channel variants, after every main app (the category's full list).
    ///     Without it they are left out (top apps, tiles, recommendations).
    public func apps(
        in category: AppCategory, kind: PackageKind = .cask, limit: Int? = nil, includingVariants: Bool = false
    ) -> [CatalogApp] {
        derived("apps:\(category.rawValue):\(kind.rawValue):\(limit ?? -1):\(includingVariants)") {
            makeApps(in: category, kind: kind, limit: limit, includingVariants: includingVariants)
        }
    }

    private func makeApps(
        in category: AppCategory, kind: PackageKind, limit: Int?, includingVariants: Bool
    ) -> [CatalogApp] {
        let ids = snapshot.categoryIndex[category] ?? []
        var main: [CatalogApp] = []
        var variants: [CatalogApp] = []
        for id in ids {
            guard let app = snapshot.apps[id], isVisible(app), app.listedKind == kind else { continue }
            if app.isChannelVariant {
                if includingVariants { variants.append(app) }
                continue
            }
            main.append(app)
            if let limit, main.count >= limit { break }
        }
        guard !variants.isEmpty else { return main }
        let all = main + variants
        return limit.map { Array(all.prefix($0)) } ?? all
    }

    /// How many visible apps the category holds on one side of the store, channel variants included (its full list
    /// shows them).
    public func appCount(in category: AppCategory, kind: PackageKind = .cask) -> Int {
        derived("appCount:\(category.rawValue):\(kind.rawValue)") { makeAppCount(in: category, kind: kind) }
    }

    private func makeAppCount(in category: AppCategory, kind: PackageKind) -> Int {
        (snapshot.categoryIndex[category] ?? []).count { id in
            guard let app = snapshot.apps[id] else { return false }
            return isVisible(app) && app.listedKind == kind
        }
    }

    // MARK: Editorial

    public var visibleStories: [FeaturedStory] {
        snapshot.stories.filter { story in
            (!story.requiresFormulae || preferences.showCommandLineTools)
                && story.appIDs.contains { snapshot.app($0).map(isVisible) ?? false }
        }
    }

    public var visibleCollections: [EditorialCollection] {
        derived("visibleCollections") { makeVisibleCollections() }
    }

    private func makeVisibleCollections() -> [EditorialCollection] {
        snapshot.collections.filter { collection in
            (!collection.requiresFormulae || preferences.showCommandLineTools)
                && apps(collection.appIDs).count >= 3
        }
    }

    public func collection(_ id: String) -> EditorialCollection? {
        snapshot.collections.first { $0.id == id }
    }

    /// How many packages Homebrew itself offers (not the developers' sources) on one side of the store, whatever is
    /// shown: the Homebrew page's "Reviewed by Homebrew · 4,185 casks and 7,950 formulae". Formulae are in the
    /// catalog only in expert mode, where that page is.
    public func homebrewPackageCount(of kind: PackageKind) -> Int {
        derived("homebrewPackageCount:\(kind.rawValue)") {
            snapshot.apps.values.count { $0.listedKind == kind && !$0.id.token.contains("/") }
        }
    }

    /// Recently added casks (CaskFlow added dates), newest first, without channel variants.
    public func newApps(limit: Int = 30) -> [CatalogApp] {
        derived("newApps:\(limit)") { makeNewApps(limit: limit) }
    }

    private func makeNewApps(limit: Int) -> [CatalogApp] {
        Array(snapshot.apps.values
            .filter { isVisible($0) && !$0.isCommandLine && $0.addedDate != nil && !$0.isDeprecated && !$0.isChannelVariant }
            .sorted { ($0.addedDate ?? .distantPast) > ($1.addedDate ?? .distantPast) }
            .prefix(limit))
    }

    // MARK: Recommendations

    /// Apps by the same developer, most installed first.
    public func apps(byDeveloper developer: String, excluding id: AppID? = nil, limit: Int = 12) -> [CatalogApp] {
        Array(snapshot.apps.values
            .filter { $0.developer == developer && $0.id != id && isVisible($0) }
            .sorted { ($0.installs30d ?? 0) > ($1.installs30d ?? 0) }
            .prefix(limit))
    }

    /// What `recommendations()` depends on besides the catalog: the apps the user chose and every app they have.
    /// A view that keeps the shelf keys it by this and the catalog version, so an app that was just installed leaves
    /// the shelf and "Because you use X" goes when X is removed.
    public var recommendationBasis: RecommendationBasis {
        RecommendationBasis(
            // On this Mac: an app moved to the Trash by hand explains no pick ("Because you use X") and can be
            // recommended again.
            chosen: Set(packagesOnThisMac.lazy.filter { !$0.isDependency }.map(\.appID)),
            owned: Set(packagesOnThisMac.map(\.appID)).union(externallyInstalled.keys)
        )
    }

    /// Popular apps from the categories the user already uses, which they don't have yet. No channel variants.
    public func recommendations(limit: Int = 12) -> [CatalogApp] {
        var weights: [AppCategory: Int] = [:]
        // Only apps the user chose: the shelf shows apps, so dependency libraries and tool-only categories
        // (shell, languages …) would crowd out the categories that can fill it.
        let here = packagesOnThisMac
        for pkg in here where !pkg.isDependency {
            guard let app = snapshot.app(pkg.appID), !app.isCommandLine else { continue }
            for category in app.categories.prefix(2) {
                weights[category, default: 0] += 1
            }
        }
        let owned = Set(here.map(\.appID)).union(externallyInstalled.keys)
        guard !weights.isEmpty else {
            return Array(popularApps(limit: limit * 2).filter { !owned.contains($0.id) }.prefix(limit))
        }
        var picks: [CatalogApp] = []
        var seen = Set<AppID>()
        // Ties in the category's title order, so the shelf doesn't reshuffle between launches (dictionary order).
        let ranked = weights.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.title < $1.key.title }.map(\.key)
        // Round-robin across the user's top categories so one category doesn't dominate.
        let pools = ranked.prefix(5).map { apps(in: $0, limit: 40).filter { !owned.contains($0.id) } }
        var index = 0
        while picks.count < limit, pools.contains(where: { index < $0.count }) {
            for pool in pools where index < pool.count {
                let app = pool[index]
                if seen.insert(app.id).inserted { picks.append(app) }
                if picks.count >= limit { break }
            }
            index += 1
        }
        // Top up with popular apps when the user's categories are small, so the shelf isn't short.
        if picks.count < limit {
            for app in popularApps(limit: limit * 3) where !owned.contains(app.id) {
                guard seen.insert(app.id).inserted else { continue }
                picks.append(app)
                if picks.count >= limit { break }
            }
        }
        return picks
    }

    /// Rank of the app in the top chart of its side of the store (for the info strip), if it's in the top 200.
    public func chartRank(of id: AppID) -> Int? {
        guard let app = snapshot.app(id) else { return nil }
        let entries = snapshot.analytics[.top(app.listedKind)]?[.days30] ?? []
        var rank = 0
        for entry in entries.prefix(400) {
            guard let candidate = snapshot.app(entry.id), isVisible(candidate),
                  candidate.listedKind == app.listedKind else { continue }
            rank += 1
            if candidate.id == app.id { return rank }
            if rank >= 200 { break }
        }
        return nil
    }
}

/// See `HopperyModel.recommendationBasis`.
public struct RecommendationBasis: Hashable, Sendable {
    /// Installed apps that aren't dependencies: the shelf's categories and its "Because you use …" notes.
    public let chosen: Set<AppID>
    /// Everything installed or found in Applications: never recommended.
    public let owned: Set<AppID>
}

// MARK: - Spelling suggestions

/// "Did you mean …?" for a search without results: the app whose name is the fewest edits away from what was typed
/// (Damerau–Levenshtein in its optimal-string-alignment form: insert, delete or replace a letter, or swap two
/// neighbours, so "fierfox" is one edit from "firefox").
///
/// The query is compared with the app's whole name and its token, spaces, hyphens, dots and underscores left out,
/// and a one-word query also with each word of the name ("chrme" → Google Chrome). Never with a piece of a word,
/// so "fier" doesn't find "Proxifier". The edits allowed grow with the query's length (`allowedEdits(forLength:)`).
/// Among equally close apps the one with more installs wins; deprecated apps and cask channel variants come last.
public struct SpellingMatcher: Sendable {
    /// The query's letters, folded, without separators.
    private let letters: [Unicode.Scalar]
    private let isOneWord: Bool
    /// The most edits a suggestion may be away from the query.
    public let maxEdits: Int

    /// Nil for a query too short to correct (three letters or fewer).
    public init?(query: String) {
        let folded = Self.fold(query)
        let letters = Array(folded.unicodeScalars.lazy.filter { !Self.isSeparator($0) })
        let maxEdits = Self.allowedEdits(forLength: letters.count)
        guard maxEdits > 0 else { return nil }
        self.letters = letters
        self.maxEdits = maxEdits
        self.isOneWord = !folded.unicodeScalars.contains { $0.properties.isWhitespace }
    }

    /// None up to 3 letters (anything is a few edits from a short word), 1 up to 5, 2 up to 9, 3 beyond.
    public static func allowedEdits(forLength length: Int) -> Int {
        switch length {
        case ..<4: 0
        case 4...5: 1
        case 6...9: 2
        default: 3
        }
    }

    /// Case and diacritics folded the way the catalog search folds names.
    public static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The closest app, or nil when none is within `maxEdits`. Checks for cancellation as it goes.
    /// - Parameter candidates: apps with their names folded by `fold(_:)` and their tokens.
    public func bestMatch(in candidates: some Sequence<(app: CatalogApp, name: String, token: String)>) -> CatalogApp? {
        var rows = EditRows()
        var best: (app: CatalogApp, distance: Int)?
        for (offset, candidate) in candidates.enumerated() {
            if offset & 0x3FF == 0, Task.isCancelled { return nil }
            // Once something matched, only as close or closer can still win.
            let limit = min(maxEdits, best?.distance ?? maxEdits)
            guard let distance = distance(toName: candidate.name, token: candidate.token, limit: limit, rows: &rows)
            else { continue }
            if let current = best, !Self.ranks(candidate.app, distance, before: current.app, current.distance) { continue }
            best = (candidate.app, distance)
        }
        return best?.app
    }

    /// `bestMatch(in:)` for apps whose names aren't folded yet.
    public func bestMatch(in apps: some Sequence<CatalogApp>) -> CatalogApp? {
        bestMatch(in: apps.lazy.map { (app: $0, name: Self.fold($0.name), token: $0.token) })
    }

    /// The fewest edits from the query to the name, the token or (one-word query) a word of the name.
    private func distance(toName name: String, token: String, limit: Int, rows: inout EditRows) -> Int? {
        var best = rows.distance(from: letters, to: name, limit: limit)
        if let found = rows.distance(from: letters, to: token, limit: min(limit, (best ?? limit + 1) - 1)) {
            best = found
        }
        if isOneWord, name.unicodeScalars.contains(" ") {
            for word in name.split(separator: " ") where word.unicodeScalars.count >= 3 {
                let bound = min(limit, (best ?? limit + 1) - 1)
                guard bound >= 0 else { break }
                if let found = rows.distance(from: letters, to: word, limit: bound) { best = found }
            }
        }
        return best
    }

    /// Closer first; then main apps before deprecated apps and channel variants; then more installs; then the name.
    private static func ranks(_ app: CatalogApp, _ distance: Int, before other: CatalogApp, _ otherDistance: Int) -> Bool {
        if distance != otherDistance { return distance < otherDistance }
        let demoted = app.isDeprecated || app.isChannelVariant
        let otherDemoted = other.isDeprecated || other.isChannelVariant
        if demoted != otherDemoted { return !demoted }
        let installs = app.installs30d ?? 0, otherInstalls = other.installs30d ?? 0
        if installs != otherInstalls { return installs > otherInstalls }
        return app.name < other.name
    }

    fileprivate static func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar == "-" || scalar == "_" || scalar == "."
    }
}

/// The rows of the edit distance table, kept between comparisons so a pass over the catalog doesn't allocate.
private struct EditRows {
    private var older: [Int] = []
    private var previous: [Int] = []
    private var current: [Int] = []

    /// Edits from `pattern` to the letters of `text` (separators skipped); nil when more than `limit`.
    mutating func distance(from pattern: [Unicode.Scalar], to text: some StringProtocol, limit: Int) -> Int? {
        guard limit >= 0 else { return nil }
        let m = pattern.count
        var length = 0
        for scalar in text.unicodeScalars where !SpellingMatcher.isSeparator(scalar) { length += 1 }
        guard abs(length - m) <= limit else { return nil }
        guard m > 0, length > 0 else { return max(m, length) }

        // Row 0 (no letters of `text` yet): `column` edits. `older` is only read from row 2 on, when it holds row 0.
        previous.removeAll(keepingCapacity: true)
        previous.append(contentsOf: 0...m)
        older.removeAll(keepingCapacity: true)
        older.append(contentsOf: 0...m)
        if current.count != m + 1 { current = Array(repeating: 0, count: m + 1) }

        var row = 0
        var last: Unicode.Scalar?
        for letter in text.unicodeScalars where !SpellingMatcher.isSeparator(letter) {
            row += 1
            current[0] = row
            var rowMinimum = row
            for column in 1...m {
                let cost = pattern[column - 1] == letter ? 0 : 1
                var value = min(previous[column] + 1, current[column - 1] + 1, previous[column - 1] + cost)
                // Two neighbours swapped ("ie" for "ei") count as one edit.
                if row > 1, column > 1, letter == pattern[column - 2], last == pattern[column - 1] {
                    value = min(value, older[column - 2] + 1)
                }
                current[column] = value
                rowMinimum = min(rowMinimum, value)
            }
            // Every later cell is at least this row's smallest.
            if rowMinimum > limit { return nil }
            swap(&older, &previous)
            swap(&previous, &current)
            last = letter
        }
        let result = previous[m]
        return result <= limit ? result : nil
    }
}
