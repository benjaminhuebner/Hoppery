//
//  DiscoverPage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The Discover page: the title, the featured apps, then the sections, divided by hairlines (`DividedSections`).
/// Every section has a title only, except Recommended for You, whose one line says why.
///
/// - Featured (`FeaturedHero`): one card per app with its real window; arrows, swipe and page dots.
/// - **Trending**: cards with each app's window and its icon, in a sideways row (`TrendingSection`).
/// - **Collections** (cards with their apps' icons) and **Recommended for You** (lockups), in sideways shelves.
/// - **Browse by Category**: cards with three app icons, the biggest category first, in a sideways shelf.
/// - **Top Apps** (the first eight of the 30-day chart as rows in two columns, without rank numbers) and **Just
///   Added** (lockups).
///
/// Collections and categories show icons and text only; picture sections and app lists take turns. A section with
/// fewer than three items is left out together with its hairline. No app appears twice in the first sections:
/// Trending leaves out the featured apps and Top Apps' eight, Recommended leaves out all of them.
///
/// Every list is derived once per catalog version (`Memo` keyed by `CatalogStamp`). Recommended, Just Added and
/// Trending's fallback lockups share one column count (3, or 2 when the page's column is under 860 pt), so their
/// lockups line up.
struct DiscoverPage: View {
    @EnvironmentModel private var model
    /// Lockup columns of Trending, Recommended and Just Added.
    @State private var columns = 3
    @State private var picksMemo = Memo<DiscoverPicks.Key, DiscoverPicks>()

    var body: some View {
        let stamp = CatalogStamp(model)
        let loader = FeaturedHero.loader
        let featured = loader.currentAppIDs
        let columns = self.columns
        let trendingCards = TrendingSection.loader.currentAppIDs
        let picks = picksMemo(DiscoverPicks.Key(stamp: stamp, featured: featured, trendingCards: trendingCards, columns: columns)) {
            DiscoverPicks(model: model, featured: featured, trendingCards: trendingCards, columns: columns)
        }
        PageScroll(title: "Discover") {
            PageHeader(title: "Discover")
                .padding(.bottom, Theme.Spacing.headerGap)
            // The sections are one child of the page's lazy stack, in a plain stack, so they stay alive while Discover
            // is open: as direct children of the lazy stack each was rebuilt whenever it scrolled back into view, a
            // visible hitch per shelf. There are seven at most, and each shelf's own lazy row builds only the tiles
            // in view.
            //
            // The shelves and the hero run to the window's edges (their content margins keep the first item on the
            // page margin), so the sections undo the page's margin and the rows put it back.
            VStack(alignment: .leading, spacing: 0) {
                DividedSections(inset: Theme.Spacing.pageMargin) {
                    // Without candidates there is no hero and no line under it.
                    if loader.state != .empty {
                        FeaturedHero()
                    }
                    // Trending looks its pictures up once the hero has its own: they share the probe's four slots,
                    // and the hero is what the page opens on.
                    TrendingSection(candidates: picks.trendingCandidates, lockups: picks.trending, columns: columns,
                                    startsLookup: loader.state != .loading)
                    CollectionsShelf()
                    RecommendedShelf(excluded: picks.shownIDs, columns: columns)
                    CategoryTiles()
                    TopAppsSection(entries: picks.topApps)
                        .padding(.horizontal, Theme.Spacing.pageMargin)
                    JustAddedShelf(columns: columns)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, -Theme.Spacing.pageMargin)
        }
        .onGeometryChange(for: Int.self) { proxy in
            proxy.size.width - 2 * Theme.Spacing.pageMargin >= 860 ? 3 : 2
        } action: { self.columns = $0 }
        // The featured pages are looked up here, not in the hero: the hero is left out while it has nothing.
        .task(id: stamp) {
            FeaturedHero.load(model: model)
        }
    }
}

// MARK: - Picks

/// The apps of the popular-now part, derived together so neither section repeats the other: Top Apps' eight, and
/// Trending without them and without the featured apps.
struct DiscoverPicks {
    struct Key: Equatable {
        let stamp: CatalogStamp
        let featured: [AppID]
        /// The apps Trending shows as cards (they have a picture); empty while it shows lockups.
        let trendingCards: [AppID]
        let columns: Int
    }

    /// Trending's lockups, when there are no cards: two rows of `columns`.
    let trending: [CatalogApp]
    /// The trending apps a card is looked up for, most wanted first.
    let trendingCandidates: [CatalogApp]
    /// The first eight of the 30-day chart, ranked 1 to 8 (no channel variants).
    let topApps: [ChartEntry]
    /// Everything the hero, Trending and Top Apps show: Recommended leaves these out.
    let shownIDs: Set<AppID>

    @MainActor
    init(model: HopperyModel, featured: [AppID], trendingCards: [AppID], columns: Int) {
        let top = model.chart(.topCasks, limit: 30)
            .filter { !$0.app.isChannelVariant }
            .prefix(8)
            .enumerated()
            .map { index, entry in ChartEntry(app: entry.app, rank: index + 1, count: entry.count) }
        let excluded = Set(featured).union(top.map(\.app.id))
        let candidates = Array(model.chart(.trending, limit: 40).lazy
            .map(\.app)
            .filter { !$0.isChannelVariant && !excluded.contains($0.id) }
            .prefix(TrendingSection.candidateLimit))
        let trending = Array(candidates.prefix(columns * 2))
        topApps = top
        self.trending = trending
        trendingCandidates = candidates
        shownIDs = excluded.union(trendingCards.isEmpty ? trending.map(\.id) : trendingCards)
    }
}

// MARK: - Trending

/// Apps more people are getting right now, as cards in one row that scrolls sideways: each trending app that has a
/// real window to show (`TrendingCard`), in the chart's order. See All opens the Trending chart.
///
/// The pictures are looked up like the featured ones (`HeroLoader`), after the hero's and at a low priority, so that
/// work gives way to scrolling; placeholders hold the row meanwhile. With fewer than three such apps Trending shows
/// lockups instead: two rows of `columns`.
struct TrendingSection: View {
    /// The trending apps a card is looked up for, most wanted first.
    let candidates: [CatalogApp]
    /// The first of them as lockups, for when there are no cards.
    let lockups: [CatalogApp]
    let columns: Int
    /// False while the featured hero is still looking for its pictures: Trending waits its turn (placeholders).
    var startsLookup = true

    @EnvironmentModel private var model

    /// How many trending apps are asked for a picture.
    static let candidateLimit = 24
    /// The narrowest a card may get before one fewer stands in the row.
    static let minCardWidth: CGFloat = 280

    /// The loader of the cards' pictures; the page reads it, so Recommended doesn't repeat the cards' apps.
    static var loader: HeroLoader {
        .named("discover-trending", limit: 9, maxPixelSize: TrendingCard.screenshotPixelSize, priority: .utility)
    }

    var body: some View {
        if candidates.count >= 3 {
            let loader = Self.loader
            let items = cards(loader.state)
            Group {
                if items.count >= 3 {
                    TileShelf(title: "Trending", seeAll: .chart(.trending), items: items,
                              minTileWidth: Self.minCardWidth, counts: 2...4) {
                        TrendingCard(item: $0)
                    }
                } else if loader.state == .loading || loader.isLooking {
                    TileShelf(title: "Trending", seeAll: .chart(.trending), items: Placeholder.three,
                              minTileWidth: Self.minCardWidth, counts: 2...4) { _ in
                        TrendingCardPlaceholder()
                    }
                } else {
                    lockupGrid
                }
            }
            .arrivalAnimation(value: items.count >= 3)
            .task(id: LookupKey(ids: candidates.map(\.id), starts: startsLookup)) {
                guard startsLookup else { return }
                loader.load(candidates, model: model)
            }
        }
    }

    private func cards(_ state: HeroLoader.State) -> [HeroItem] {
        if case .carousel(let items) = state { return items }
        return []
    }

    private var lockupGrid: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            SectionHeader("Trending", seeAll: .chart(.trending))
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: Theme.Spacing.itemGap, alignment: .top),
                    count: columns
                ),
                alignment: .leading,
                spacing: Theme.Spacing.itemRowGap
            ) {
                ForEach(lockups) { AppCard(app: $0) }
            }
        }
        .padding(.horizontal, Theme.Spacing.pageMargin)
    }

    private struct Placeholder: Identifiable {
        let id: Int
        static let three = (0..<3).map(Placeholder.init)
    }

    /// What starts the lookup (again): other candidates, or the hero being done with its own.
    private struct LookupKey: Equatable {
        let ids: [AppID]
        let starts: Bool
    }
}

// MARK: - Top Apps

/// The eight most downloaded Mac apps of the month as rows without rank numbers: 1–4 down the left column, 5–8 down
/// the right; one column under 680 pt (two 320 pt columns and their gap), so a narrow window doesn't cut the
/// descriptions. See All opens the chart.
private struct TopAppsSection: View {
    let entries: [ChartEntry]

    @EnvironmentModel private var model

    var body: some View {
        if entries.count >= 3 {
            VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
                // The chart's own name: "Top Casks" in expert mode, where it also ranks the casks without an app.
                SectionHeader(ChartKind.topCasks.title(expert: model.preferences.expertMode), seeAll: .chart(.topCasks))
                // No rank numbers on Discover: the chart behind See All has them.
                RowBlocks(
                    entries, minColumnWidth: 320, order: .ranked,
                    separatorInset: AppListRow.textInset(iconSize: Theme.IconSize.list)
                ) { entry in
                    // The lockups' icon size, larger than the rows' default.
                    AppListRow(app: entry.app, iconSize: Theme.IconSize.list)
                }
            }
        }
    }
}

// MARK: - Lockup shelves

/// A section of lockups in one row that scrolls sideways (trackpad, Magic Mouse, Shift-wheel) and runs to the page's
/// edges. Its lockups are as wide as Trending's columns, so the two line up; the row snaps to them. Round glass
/// arrows appear while the pointer is over it, 12 pt inside the first and last lockup.
private struct AppShelf: View {
    struct Item: Identifiable {
        let app: CatalogApp
        /// A quiet line under what the app does ("Yesterday").
        var note: String?
        /// The tooltip ("Because you use Xcode").
        var help: String?
        var id: AppID { app.id }
    }

    let title: String
    var subtitle: String?
    let seeAll: StoreRoute?
    let items: [Item]
    let columns: Int

    /// The first lockup shown; nil until the row was scrolled (the first one).
    @State private var leadingID: AppID?
    /// From one lockup to the next (a lockup's width and the gap), for a light swipe; nil until the row's width is
    /// known.
    @State private var step: CGFloat?

    var body: some View {
        let first = leadingID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            SectionHeader(title, subtitle: subtitle, seeAll: seeAll)
                .padding(.horizontal, Theme.Spacing.pageMargin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Theme.Spacing.itemGap) {
                    ForEach(items) { item in
                        lockup(item)
                            .containerRelativeFrame(.horizontal, count: columns, spacing: Theme.Spacing.itemGap)
                    }
                }
                .scrollTargetLayout()
            }
            // Keep `scrollPosition(id:)`: with a `ScrollPosition` worked out from the offset instead, every shelf
            // redrew its contents on every frame while the page scrolled.
            // A light swipe moves the row by a lockup (`SwipePaging`).
            .swipePaging(.viewAligned(step: step, limitBehavior: .automatic))
            .scrollPosition(id: $leadingID, anchor: .leading)
            .contentMargins(.horizontal, Theme.Spacing.pageMargin, for: .scrollContent)
            .scrollIndicators(.never)
            .discoverRowScrolling()
            .onGeometryChange(for: CGFloat.self) { [columns] proxy in
                let gap = Theme.Spacing.itemGap
                let room = proxy.size.width - 2 * Theme.Spacing.pageMargin
                return ((room - CGFloat(columns - 1) * gap) / CGFloat(columns) + gap).rounded()
            } action: { step = $0 }
            .hoverPaging(
                canGoBack: first > 0,
                canGoForward: first + columns < items.count,
                inset: Theme.Spacing.pageMargin + Theme.Spacing.m
            ) { direction in
                let target = min(max(0, first + direction * columns), max(0, items.count - columns))
                withBrewAnimation(Theme.Motion.page) { leadingID = items[target].id }
            }
        }
    }

    @ViewBuilder
    private func lockup(_ item: Item) -> some View {
        if let help = item.help {
            AppCard(app: item.app, note: item.note)
                .help(help)
        } else {
            AppCard(app: item.app, note: item.note)
        }
    }
}

/// Popular apps from the categories of the installed apps, none of them already shown above. The one line under the
/// title says why, once for the whole row ("Because you use Xcode and Docker Desktop"); each lockup's tooltip names
/// the app it's based on.
private struct RecommendedShelf: View {
    /// Apps the sections above already show.
    let excluded: Set<AppID>
    let columns: Int

    @EnvironmentModel private var model
    @State private var picks = Memo<RecommendationKey, Recommendation>()

    struct Recommendation {
        let items: [AppShelf.Item]
        /// "Because you use A and B"; nil when no pick is based on an installed app.
        let reason: String?
    }

    var body: some View {
        if model.hasLoadedInstalled {
            // Keyed by what's installed too: an app just installed leaves the shelf, and "Because you use X" goes
            // when X is removed.
            let key = RecommendationKey(stamp: CatalogStamp(model), basis: model.recommendationBasis,
                                        excluded: excluded)
            let recommendation = picks(key, make)
            if recommendation.items.count >= 3 {
                AppShelf(title: "Recommended for You", subtitle: recommendation.reason, seeAll: nil,
                         items: recommendation.items, columns: columns)
            }
        }
    }

    private func make() -> Recommendation {
        let installed = model.installedApps.filter { !$0.isCommandLine }
        guard !installed.isEmpty else { return Recommendation(items: [], reason: nil) }
        let apps = model.recommendations(limit: 12 + excluded.count)
            .filter { !excluded.contains($0.id) }
            .prefix(12)
        // Each pick's basis: the first installed app that shares a category with it.
        var explained: [AppID: Int] = [:]
        var bases: [CatalogApp] = []
        let items = apps.map { app in
            let basis = installed.first { other in other.categories.contains { app.categories.contains($0) } }
            if let basis {
                if explained[basis.id] == nil { bases.append(basis) }
                explained[basis.id, default: 0] += 1
            }
            return AppShelf.Item(app: app, help: basis.map { "Because you use \($0.name)" })
        }
        // The apps that explain the most picks first; ties keep the order they first appeared in.
        let ranked = bases.enumerated()
            .sorted { lhs, rhs in
                let left = explained[lhs.element.id] ?? 0, right = explained[rhs.element.id] ?? 0
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            .map(\.element.name)
        return Recommendation(items: items, reason: Self.reason(ranked))
    }

    /// "Because you use A", "Because you use A and B", "Because you use A, B and others".
    static func reason(_ names: [String]) -> String? {
        switch names.count {
        case 0: nil
        case 1: "Because you use \(names[0])"
        case 2: "Because you use \(names[0]) and \(names[1])"
        default: "Because you use \(names[0]), \(names[1]) and others"
        }
    }
}

/// Keys the cached recommendations: the catalog version, the installed apps they were picked for and the apps the
/// sections above show.
struct RecommendationKey: Equatable {
    let stamp: CatalogStamp
    let basis: RecommendationBasis
    let excluded: Set<AppID>
}

/// The Mac apps added to Homebrew most recently; each lockup's note is the day it was added ("Yesterday"). The shelf
/// takes the newest 24 and shows the ones with an icon first (newest first among them), so the page doesn't end on a
/// row of blank icon placeholders; See All (`.newApps`) still lists every new app in order.
private struct JustAddedShelf: View {
    let columns: Int

    @EnvironmentModel private var model
    @State private var fresh = Memo<CatalogStamp, [AppShelf.Item]>()

    var body: some View {
        let items = fresh(CatalogStamp(model)) {
            let recent = model.newApps(limit: 24)
            // A stable partition: the order by date stays within each group.
            let withIcon = recent.filter { $0.iconURL != nil }
            let withoutIcon = recent.filter { $0.iconURL == nil }
            return (withIcon + withoutIcon).prefix(12).map { app in
                AppShelf.Item(app: app, note: app.addedDate.map { StoreText.addedShort($0) })
            }
        }
        if items.count >= 3 {
            AppShelf(title: "Just Added", seeAll: .newApps, items: items, columns: columns)
        }
    }
}

// MARK: - Tile shelves

/// A section of tiles in one row that scrolls sideways and runs to the page's edges: as many tiles side by side as
/// `minTileWidth` allows within `counts`, snapping to them. Round glass arrows appear while the pointer is over the
/// row, 12 pt inside the first and last tile, centered on the row.
private struct TileShelf<Item: Identifiable, Tile: View>: View {
    let title: String
    /// Where "See All" leads; nil shows none.
    var seeAll: StoreRoute?
    let items: [Item]
    /// The narrowest a tile may get before one fewer fits.
    let minTileWidth: CGFloat
    /// How few and how many tiles stand side by side.
    let counts: ClosedRange<Int>
    @ViewBuilder let tile: (Item) -> Tile

    @State private var leadingID: Item.ID?
    @State private var layout: ShelfLayout?

    var body: some View {
        let count = layout?.count ?? counts.lowerBound
        let first = leadingID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            SectionHeader(title, seeAll: seeAll)
                .padding(.horizontal, Theme.Spacing.pageMargin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Theme.Spacing.itemGap) {
                    ForEach(items) { item in
                        tile(item)
                            .containerRelativeFrame(.horizontal, count: count, spacing: Theme.Spacing.itemGap)
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            // `scrollPosition(id:)` on purpose: see `AppShelf`. A light swipe moves the row by a tile.
            .swipePaging(.viewAligned(step: layout.map { $0.tileWidth + Theme.Spacing.itemGap }, limitBehavior: .automatic))
            .scrollPosition(id: $leadingID, anchor: .leading)
            .contentMargins(.horizontal, Theme.Spacing.pageMargin, for: .scrollContent)
            .scrollIndicators(.never)
            .discoverRowScrolling()
            .onGeometryChange(for: ShelfLayout.self) { [minTileWidth, counts] proxy in
                ShelfLayout(width: proxy.size.width, minTileWidth: minTileWidth, counts: counts)
            } action: { layout = $0 }
            .hoverPaging(
                canGoBack: first > 0,
                canGoForward: first + count < items.count,
                inset: Theme.Spacing.pageMargin + Theme.Spacing.m
            ) { direction in
                let target = min(max(0, first + direction * count), max(0, items.count - count))
                withBrewAnimation(Theme.Motion.page) { leadingID = items[target].id }
            }
        }
    }
}

/// How many tiles of a shelf fit side by side, and how wide each is.
nonisolated private struct ShelfLayout: Equatable, Sendable {
    var count: Int
    var tileWidth: CGFloat

    /// For a shelf `width` wide (edge to edge): as many tiles of at least `minTileWidth` as fit between the page
    /// margins, within `counts`.
    init(width: CGFloat, minTileWidth: CGFloat, counts: ClosedRange<Int>) {
        let gap = Theme.Spacing.itemGap
        let room = width - 2 * Theme.Spacing.pageMargin
        count = min(max(Int((room + gap) / (minTileWidth + gap)), counts.lowerBound), counts.upperBound)
        tileWidth = ((room - CGFloat(count - 1) * gap) / CGFloat(count)).rounded()
    }
}

// MARK: - Collections

/// Every curated collection as a card: its title, one line, how many apps it holds and the icons of its first
/// apps, so a collection reads as several apps. One to three across by width, each opening the collection. On
/// Discover a card is one target as a whole; what stands on the canvas is an app with its own Get.
private struct CollectionsShelf: View {
    @EnvironmentModel private var model
    @State private var strips = Memo<CatalogStamp, [CollectionCard.Item]>()

    var body: some View {
        let strips = strips(CatalogStamp(model)) {
            model.visibleCollections.compactMap { collection in
                let apps = model.apps(collection.appIDs)
                return apps.count >= 3 ? CollectionCard.Item(collection: collection, apps: apps) : nil
            }
        }
        if strips.count >= 3 {
            TileShelf(title: "Collections", items: strips, minTileWidth: CollectionCard.minWidth, counts: 1...3) {
                CollectionCard(item: $0)
            }
        }
    }
}

/// One collection: title and line, the count at the trailing end, and under them up to six of its apps' icons with
/// "+6" for the rest. The whole card opens the collection (`CardButtonStyle`).
private struct CollectionCard: View {
    struct Item: Identifiable {
        let collection: EditorialCollection
        let apps: [CatalogApp]
        var id: String { collection.id }
    }

    let item: Item

    @EnvironmentModel private var model

    /// How many icons a card shows before "+n".
    static let iconLimit = 6
    /// Six icons, their gaps, the "+n" and the card's padding fit in this.
    static let minWidth: CGFloat = 452

    var body: some View {
        let shown = Array(item.apps.prefix(Self.iconLimit))
        let more = item.apps.count - shown.count
        NavigationLink(value: StoreRoute.collection(item.collection.id)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.m) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text(item.collection.title)
                            .cardTitle()
                            .lineLimit(1)
                        if let line = item.collection.subtitle, !line.isEmpty {
                            Text(line)
                                .secondaryText()
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(model.preferences.noun(forKindsOf: item.apps).count(item.apps.count))
                        .secondaryText()
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(shown) { app in
                        AppIconView(app: app, size: Theme.IconSize.listCard)
                    }
                    if more > 0 {
                        Text(verbatim: "+\(more)")
                            .font(Theme.Typography.secondary.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.brewTextSecondary)
                    }
                }
                // Icons carry their own margin; pull the row out so the first icon lines up with the title.
                .padding(.leading, -Theme.Spacing.xs)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.cardPadding)
        }
        .buttonStyle(.brewCard)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the collection")
    }
}

// MARK: - Categories

/// Every Mac app category as a card (`CategoryCard` without its checkbox), the biggest first, in a sideways shelf
/// of three to six across. All categories are in the shelf, so it needs no See All.
private struct CategoryTiles: View {
    @EnvironmentModel private var model
    @State private var tiles = Memo<CatalogStamp, [Tile]>()

    struct Tile: Identifiable {
        let category: AppCategory
        let count: Int
        var id: AppCategory { category }
    }

    var body: some View {
        let tiles = tiles(CatalogStamp(model)) {
            model.categories()
                .map { Tile(category: $0, count: model.appCount(in: $0)) }
                .sorted { $0.count > $1.count }
        }
        if tiles.count >= 3 {
            TileShelf(title: "Browse by Category", items: tiles, minTileWidth: 212, counts: 3...6) { tile in
                CategoryCard(category: tile.category, showsSidebarCheckbox: false)
            }
        }
    }
}

// MARK: - Shelf scrolling

extension View {
    /// What every sideways row of Discover (the hero, the shelves) does with its scroll view: it is clipped to the
    /// page's column, so what scrolls past the leading edge isn't drawn under the sidebar's glass.
    func discoverRowScrolling() -> some View {
        clipped()
    }
}

#Preview("Discover page") {
    NavigationStack { DiscoverPage() }
        .frame(width: 1240, height: 1100)
        .environment(HopperyModel.preview())
}
