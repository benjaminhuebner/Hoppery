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

    /// How many visible apps the category holds on one side of the store, channel variants included (its full list
    /// shows them).
    public func appCount(in category: AppCategory, kind: PackageKind = .cask) -> Int {
        derived("appCount:\(category.rawValue):\(kind.rawValue)") { makeAppCount(in: category, kind: kind) }
    }

    // MARK: Editorial

    public var visibleStories: [FeaturedStory] {
        snapshot.stories.filter { story in
            (!story.requiresFormulae || preferences.showCommandLineTools)
                && story.appIDs.contains { snapshot.app($0).map(isVisible) ?? false }
        }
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
}
