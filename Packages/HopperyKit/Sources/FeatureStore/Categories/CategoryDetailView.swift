//
//  CategoryDetailView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// How a category's apps are ordered.
enum CategorySort: String, CaseIterable, Identifiable {
    case popular, name, newest, updated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: String(localized: "Most Popular", bundle: #bundle, comment: "A sort order.")
        case .name: String(localized: "Name", bundle: #bundle, comment: "A sort order.")
        case .newest: String(localized: "Recently Added", bundle: #bundle, comment: "A sort order.")
        case .updated:
            String(localized: "Recently Updated (sort)", defaultValue: "Recently Updated", bundle: #bundle,
                   comment: "A sort order: the newest version first.")
        }
    }
}

/// A category page for one side of the store. Hero and Top Apps leave out cask channel variants (`firefox@nightly`);
/// the full grid lists them after the apps. Its words follow the mode (`KindNoun`).
struct CategoryDetailView: View {
    private let category: AppCategory
    private let kind: PackageKind

    @EnvironmentModel private var model
    @State private var sort: CategorySort = .popular
    /// The apps Top Apps shows; Most Popular below leaves them out, so the first screen doesn't show them twice.
    @State private var shownTop: [AppID] = []
    @State private var immediate = Memo<ListKey, [CatalogApp]>()
    /// The list sorted by name, once it's ready.
    @State private var byName: SortedByName?
    @State private var shelves = Memo<ShelvesKey, CategoryShelves>()
    /// Lockup columns of the shelves, as on Discover.
    @State private var columns = 3

    private static let panelCount = 5
    /// The apps the hero may feature come from this many of the most popular.
    private static let heroPoolCount = 20

    init(category: AppCategory, kind: PackageKind = .cask) {
        self.category = category
        self.kind = kind
    }

    var body: some View {
        let noun = model.preferences.noun(for: kind)
        CatalogGate(title: category.title) {
            let total = model.appCount(in: category, kind: kind)
            // Top apps leave out channel variants (`firefox@nightly`); a category of nothing else has no top row.
            let popular = kind == .formula ? [] : model.apps(in: category, limit: Self.heroPoolCount)
            let top = ranked(Array(popular.prefix(Self.panelCount)))
            let key = ListKey(
                stamp: CatalogStamp(model), category: category, kind: kind, sort: sort,
                shownAbove: sort == .popular && !top.isEmpty ? shownTop : []
            )
            // Everything in here is a direct child of the page's lazy stack, the rows of the list too
            // (`AppCardGrid`, `RowBlocks`): no `VStack` around the list, or all of it is built at once.
            StorePage(title: category.title, subtitle: subtitle(total: total, noun: noun)) {
                if total == 0 {
                    CategoryEmptyState(kind: kind)
                } else {
                    if !top.isEmpty {
                        // The hero features the next most popular apps first, so it doesn't repeat Top Apps.
                        let rest = Array(popular.dropFirst(Self.panelCount))
                        let topTitle = Self.topTitle(noun.variant, count: top.count)
                        CategoryTopRow(category: category, title: topTitle,
                                       top: top, heroCandidates: rest + top.map(\.app))
                            .onPreferenceChange(RankedPanelShownApps.self) { shownTop = $0 }
                        SectionDivider()
                    }
                    // Lockups, so the apps' side only (formulae are rows). They run to the page's edges, like
                    // Discover's shelves.
                    let shelves = kind == .formula ? .empty : self.shelves(
                        ShelvesKey(stamp: key.stamp, category: category, kind: kind, shownAbove: top.map(\.app.id))
                    ) {
                        CategoryShelves(RecentApps(apps: model.apps(in: category, kind: kind),
                                                   excluding: Set(top.map(\.app.id))))
                    }
                    if shelves.new.count >= CategoryShelves.minimumCount {
                        AppShelf(title: String(localized: "Just Added", bundle: #bundle), seeAll: nil,
                                 items: shelves.new, columns: columns)
                            .padding(.horizontal, -Theme.Spacing.pageMargin)
                        SectionDivider()
                    }
                    if shelves.updated.count >= CategoryShelves.minimumCount {
                        AppShelf(title: String(localized: "Recently Updated", bundle: #bundle), seeAll: nil,
                                 items: shelves.updated, columns: columns)
                            .padding(.horizontal, -Theme.Spacing.pageMargin)
                        SectionDivider()
                    }
                    let allTitle = Self.allTitle(noun.variant)
                    SectionHeader(allTitle) {
                        if total > 1 {
                            Picker(localized("Sort by"), selection: $sort) {
                                ForEach(sorts) { sort in
                                    Text(sort.title).tag(sort)
                                }
                            }
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                    .padding(.bottom, Theme.Spacing.titleGap)
                    // Every package of the category's kind in the chosen order: lockups in a grid for casks, rows
                    // for formulae.
                    if let apps = apps(for: key) {
                        if kind == .formula {
                            AppRows(apps, inPageStack: true)
                        } else {
                            AppCardGrid(apps: apps, inPageStack: true)
                        }
                    } else {
                        LoadingStateView(layout: kind == .formula ? .list(rows: 6) : .cards(count: 12))
                    }
                }
            }
            .onGeometryChange(for: Int.self) { proxy in
                proxy.size.width - 2 * Theme.Spacing.pageMargin >= 860 ? 3 : 2
            } action: { columns = $0 }
            // On the page, which stays: on the list's rows it would run once per row, and on a row that scrolls
            // out of the window it would be cancelled.
            .task(id: key) {
                guard sort == .name else { return }
                let sorted = await CatalogSorting.byName(model.apps(in: category, kind: kind, includingVariants: true))
                guard !Task.isCancelled else { return }
                byName = SortedByName(key: key, apps: sorted)
            }
        }
    }

    // MARK: The list

    /// The apps to show for `key`: at once for Most Popular and Recently Added (kept per key in a `Memo`), so the list
    /// is there with the page and nothing fades or moves in. For Name, which compares thousands of names off the main
    /// actor, the sorted list once it's ready, until then the previous one or nothing. Most Popular leaves out the
    /// apps Top Apps shows right above it (`ListKey.shownAbove`).
    private func apps(for key: ListKey) -> [CatalogApp]? {
        switch sort {
        case .popular, .newest, .updated:
            return immediate(key) {
                // The model's category list is already in order of 30-day installs, channel variants after the apps.
                let popular = model.apps(in: category, kind: kind, includingVariants: true)
                switch sort {
                case .newest: return RecentApps.newestFirst(popular, by: \.addedDate)
                case .updated: return RecentApps.newestFirst(popular, by: \.updatedDate)
                default:
                    let above = Set(key.shownAbove)
                    return above.isEmpty ? popular : popular.filter { !above.contains($0.id) }
                }
            }
        case .name:
            return byName?.apps
        }
    }

    /// The orders the picker offers: Recently Updated only while some app of the category has a date for it.
    private var sorts: [CategorySort] {
        let hasUpdates = model.apps(in: category, kind: kind, includingVariants: true).contains { $0.updatedDate != nil }
        return CategorySort.allCases.filter { $0 != .updated || hasUpdates || sort == .updated }
    }

    private struct ShelvesKey: Hashable {
        let stamp: CatalogStamp
        let category: AppCategory
        let kind: PackageKind
        let shownAbove: [AppID]
    }

    private struct SortedByName {
        let key: ListKey
        let apps: [CatalogApp]
    }

    private struct ListKey: Hashable {
        let stamp: CatalogStamp
        let category: AppCategory
        let kind: PackageKind
        let sort: CategorySort
        let shownAbove: [AppID]
    }

    /// Category lists are sorted by 30-day installs, so their order is the rank.
    private func ranked(_ apps: [CatalogApp]) -> [ChartEntry] {
        apps.enumerated().map { index, app in
            ChartEntry(app: app, rank: index + 1, count: app.installs30d ?? 0)
        }
    }

    /// "Top Apps" over the first apps, "Top App" over one. Two strings, as the number itself isn't shown.
    private static func topTitle(_ variant: KindNoun.Variant, count: Int) -> String {
        let one = count == 1
        return switch variant {
        case .apps:
            one ? String(localized: "Top App", bundle: #bundle) : String(localized: "Top Apps", bundle: #bundle)
        case .casks:
            one ? String(localized: "Top Cask", bundle: #bundle) : String(localized: "Top Casks", bundle: #bundle)
        case .commandLineTools:
            one ? String(localized: "Top Command Line Tool", bundle: #bundle)
                : String(localized: "Top Command Line Tools", bundle: #bundle)
        case .formulae:
            one ? String(localized: "Top Formula", bundle: #bundle) : String(localized: "Top Formulae", bundle: #bundle)
        }
    }

    private static func allTitle(_ variant: KindNoun.Variant) -> String {
        switch variant {
        case .apps: String(localized: "All Apps", bundle: #bundle)
        case .casks: String(localized: "All Casks", bundle: #bundle)
        case .commandLineTools: String(localized: "All Command Line Tools", bundle: #bundle)
        case .formulae: String(localized: "All Formulae", bundle: #bundle)
        }
    }

    private func subtitle(total: Int, noun: KindNoun) -> String {
        // "0 formulae" would contradict the loading rows below while the formulae are still being added.
        if total == 0, kind == .formula, model.isLoadingFormulae { return noun.pluralTitle }
        return noun.count(total)
    }
}

/// The two shelves under a category's top row (`RecentApps`), with the date under each app.
struct CategoryShelves {
    /// A shelf with fewer apps is left out, with its line.
    static let minimumCount = 3

    let new: [AppShelf.Item]
    let updated: [AppShelf.Item]

    static let empty = CategoryShelves(new: [], updated: [])

    private init(new: [AppShelf.Item], updated: [AppShelf.Item]) {
        self.new = new
        self.updated = updated
    }

    init(_ recent: RecentApps) {
        new = recent.added.map { AppShelf.Item(app: $0, note: $0.addedDate.map { StoreText.addedShort($0) }) }
        updated = recent.updated.map { AppShelf.Item(app: $0, note: $0.updatedDate.map { StoreText.addedShort($0) }) }
    }
}

/// A hero of popular apps that have a landscape screenshot, beside the category's top five. The hero takes the apps
/// after the top five first, and the top five only when none of the others has a screenshot.
private struct CategoryTopRow: View {
    let category: AppCategory
    /// "Top Apps"; "Top Casks" in expert mode.
    let title: String
    let top: [ChartEntry]
    let heroCandidates: [CatalogApp]

    @EnvironmentModel private var model

    private var hero: HeroLoader { .named("category:\(category.rawValue)", limit: 3) }

    var body: some View {
        HeroRowLayout {
            HeroSlot(state: hero.state)
            RankedPanel(title: title, seeAll: nil, entries: top)
        }
        .task(id: heroCandidates.map(\.id)) {
            hero.load(heroCandidates, model: model)
        }
    }
}

private struct CategoryEmptyState: View {
    let kind: PackageKind

    @EnvironmentModel private var model

    var body: some View {
        if kind == .formula && !model.preferences.showCommandLineTools {
            ExpertModeRequiredState(String(
                localized: "This category lists command line tools, which are part of expert mode.", bundle: #bundle
            ))
        } else if kind == .formula && model.isLoadingFormulae {
            // Expert mode was just turned on; the category fills in once the formula index is merged.
            FormulaeLoading()
        } else {
            EmptyStateView(
                Self.emptyTitle(model.preferences.noun(for: kind).variant),
                systemImage: "square.grid.2x2",
                message: String(localized: "This category is empty right now.", bundle: #bundle)
            )
        }
    }

    private static func emptyTitle(_ variant: KindNoun.Variant) -> String {
        switch variant {
        case .apps: String(localized: "No Apps Yet", bundle: #bundle)
        case .casks: String(localized: "No Casks Yet", bundle: #bundle)
        case .commandLineTools: String(localized: "No Command Line Tools Yet", bundle: #bundle)
        case .formulae: String(localized: "No Formulae Yet", bundle: #bundle)
        }
    }
}

#Preview("Category page") {
    NavigationStack {
        CategoryDetailView(category: .developerTools)
    }
    .frame(width: 1100, height: 900)
    .environment(HopperyModel.preview())
}

#Preview("Category page, empty") {
    NavigationStack {
        CategoryDetailView(category: .games)
    }
    .frame(width: 900, height: 500)
    .environment(HopperyModel.preview())
}
