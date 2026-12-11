//
//  DiscoveryTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.08.26.
//

import Foundation
import Testing
@testable import BrewCore

/// The store's curated lists, chart periods and "Did you mean".
@MainActor
@Suite struct DiscoveryTests {
    private static func cask(
        _ token: String, _ name: String, category: [AppCategory], installs: Int, added: String? = nil
    ) -> CatalogApp {
        SampleData.cask(token, name, subtitle: name, summary: name, category: category, developer: "Example",
                        version: "1.0", installs: installs, homepage: "https://example.com", added: added)
    }

    /// The preview model with channel variants that are more popular and newer than the apps around them.
    private static func modelWithVariants() -> HopperyModel {
        let model = HopperyModel.preview()
        var snapshot = model.snapshot
        let variants = [
            cask("anytype@alpha", "Anytype Alpha", category: [.productivity, .writing], installs: 90_000, added: "2026-07-27"),
            cask("anytype@beta", "Anytype Beta", category: [.productivity, .writing], installs: 80_000, added: "2026-07-28"),
            cask("sublime-text@dev", "Sublime Text Dev", category: [.writing], installs: 70_000, added: "2026-07-29"),
            cask("firefox@nightly", "Firefox Nightly", category: [.browsers], installs: 60_000, added: "2026-07-30"),
        ]
        for app in variants {
            snapshot.apps[app.id] = app
        }
        var index: [AppCategory: [AppID]] = [:]
        for app in snapshot.apps.values.sorted(by: { ($0.installs30d ?? 0) > ($1.installs30d ?? 0) }) {
            for category in app.categories { index[category, default: []].append(app.id) }
        }
        snapshot.categoryIndex = index
        model.snapshot = snapshot
        return model
    }

    // MARK: Channel variants

    @Test func channelVariantsAreCasksWithAnAt() {
        #expect(Self.cask("firefox@nightly", "Firefox Nightly", category: [], installs: 1).isChannelVariant)
        #expect(!Self.cask("firefox", "Firefox", category: [], installs: 1).isChannelVariant)
        let python = CatalogApp(id: .formula("python@3.13"), kind: .formula, name: "python@3.13", offers: [])
        #expect(!python.isChannelVariant)
    }

    @Test func recommendationsLeaveOutChannelVariants() {
        let model = Self.modelWithVariants()
        // Firefox (browsers) and Rectangle are installed: the variants share their categories and are the most popular.
        let picks = model.recommendations(limit: 12)
        #expect(!picks.isEmpty)
        #expect(picks.allSatisfy { !$0.isChannelVariant })
        // Without installed apps the shelf is the popular apps, still without variants.
        model.installed = [:]
        #expect(model.recommendations(limit: 12).allSatisfy { !$0.isChannelVariant })
    }

    @Test func justAddedLeavesOutChannelVariants() {
        let model = Self.modelWithVariants()
        let fresh = model.newApps(limit: 10)
        #expect(fresh.map(\.id).contains(.cask("orbstack")))
        #expect(fresh.allSatisfy { !$0.isChannelVariant })
    }

    @Test func categoryTopAppsLeaveOutVariantsAndTheFullListRanksThemLast() {
        let model = Self.modelWithVariants()
        let top = model.apps(in: .productivity, limit: 3)
        #expect(top.map(\.id) == [.cask("raycast"), .cask("obsidian"), .cask("maccy")])

        let all = model.apps(in: .productivity, includingVariants: true)
        #expect(all.map(\.id) == [
            .cask("raycast"), .cask("obsidian"), .cask("maccy"), .cask("anytype@alpha"), .cask("anytype@beta"),
        ])
        // The count names every app the full list shows.
        #expect(model.appCount(in: .productivity) == all.count)
        // A category of nothing but variants has no top apps.
        #expect(model.apps(in: .writing, limit: 5).map(\.id) == [.cask("obsidian")])
    }

    @Test func searchStillFindsChannelVariants() throws {
        let model = Self.modelWithVariants()
        let nightly = try #require(model.app(.cask("firefox@nightly")))
        #expect(model.isVisible(nightly))
    }

    // MARK: Recommendations and installed apps

    @Test func recommendationBasisFollowsInstalledApps() throws {
        let model = HopperyModel.preview()
        let before = model.recommendationBasis
        let pick = try #require(model.recommendations(limit: 12).first)

        // Installing a recommended app changes the basis, and the app leaves the recommendations.
        model.installed[pick.id] = InstalledPackage(appID: pick.id, sourceID: .homebrew, token: pick.token,
                                                    kind: pick.kind, installedVersion: "1")
        let afterInstall = model.recommendationBasis
        #expect(afterInstall != before)
        #expect(afterInstall.owned.contains(pick.id))
        #expect(!model.recommendations(limit: 12).contains { $0.id == pick.id })

        // Removing an app changes it too ("Because you use Rectangle" has to go).
        model.installed[.cask("rectangle")] = nil
        let afterRemoval = model.recommendationBasis
        #expect(afterRemoval != afterInstall)
        #expect(!afterRemoval.chosen.contains(.cask("rectangle")))

        // An app turning into a dependency changes what the shelf is based on, not what's owned.
        model.installed[.formula("jq")]?.isDependency = true
        #expect(model.recommendationBasis.owned == afterRemoval.owned)
    }

    // MARK: Homebrew's own counts

    @Test func homebrewPackageCountCountsHomebrewsOwnPackagesOfASide() {
        let model = HopperyModel.preview()
        var snapshot = model.snapshot
        let ownFormulae = snapshot.apps.values.filter { $0.id.kind == .formula && !$0.id.token.contains("/") }.count
        let apps = model.homebrewPackageCount(of: .cask)
        #expect(model.homebrewPackageCount(of: .formula) == ownFormulae)

        // A developer's formula (from a tap) isn't Homebrew's own, and a formula doesn't change the apps' count.
        let tapFormula = CatalogApp(id: .formula("acme/tools/widget"), kind: .formula, name: "widget", offers: [])
        let ownFormula = CatalogApp(id: .formula("zz-new-tool"), kind: .formula, name: "zz-new-tool", offers: [])
        snapshot.apps[tapFormula.id] = tapFormula
        snapshot.apps[ownFormula.id] = ownFormula
        model.snapshot = snapshot
        #expect(model.homebrewPackageCount(of: .formula) == ownFormulae + 1)
        #expect(model.homebrewPackageCount(of: .cask) == apps)
    }

    // MARK: The store's two sides

    /// The store is split into Mac apps and what is used in Terminal (`CatalogApp.listedKind`); expert mode heads the
    /// two "Casks" and "Formulae". A cask without an app (`codex`) is on the formulae's side, as it always was with
    /// the command line tools, and hidden outside expert mode like them.
    @Test func listsAreSplitIntoAppsAndCommandLineTools() throws {
        let offer = try #require(SampleData.app("raycast").offers.first)
        let codex = CatalogApp(id: .cask("codex"), kind: .cask, name: "Codex", categories: [.developerTools],
                               installs30d: 9_000_000, isCommandLine: true, offers: [offer])
        #expect(codex.listedKind == .formula)
        #expect(SampleData.app("raycast").listedKind == .cask)

        func model(expert: Bool) -> HopperyModel {
            let model = HopperyModel.preview(expertMode: expert)
            var snapshot = model.snapshot
            snapshot.apps[codex.id] = codex
            snapshot.categoryIndex[.developerTools] = [codex.id] + (snapshot.categoryIndex[.developerTools] ?? [])
            snapshot.analytics[.topFormulae]?[.days30]?.insert(
                AnalyticsEntry(id: codex.id, rank: 0, count: 9_000_000), at: 0)
            model.snapshot = snapshot
            return model
        }

        let expert = model(expert: true)
        #expect(expert.chart(.topFormulae).first?.app.id == codex.id)
        #expect(expert.chart(.topFormulae).first?.rank == 1)
        #expect(expert.chart(.topCasks).allSatisfy { !$0.app.isCommandLine })
        #expect(expert.apps(in: .developerTools, kind: .formula).first?.id == codex.id)
        #expect(expert.apps(in: .developerTools).allSatisfy { !$0.isCommandLine })
        #expect(expert.categories(of: .formula).contains(.developerTools))
        #expect(expert.chartRank(of: codex.id) == 1)

        let standard = model(expert: false)
        #expect(!standard.apps(in: .developerTools, kind: .formula).contains { $0.id == codex.id })
        #expect(standard.categories(of: .formula).isEmpty, "no command line tools outside expert mode")
        #expect(standard.chart(.topFormulae).isEmpty)
        #expect(standard.chart(.topCasks).map(\.id) == expert.chart(.topCasks).map(\.id), "the apps are the same in both")
    }

    @Test func theWordsForAKindFollowTheMode() {
        let preferences = Preferences.inMemory()
        #expect(preferences.noun(for: .cask).count(1_204) == "1,204 apps")
        #expect(preferences.noun(for: .formula).pluralTitle == "Command Line Tools")
        #expect(ChartKind.topCasks.title(expert: false) == "Top Apps")
        #expect(SidebarItem.charts(.cask).title(expert: false) == "Charts")

        preferences.expertMode = true
        #expect(preferences.noun(for: .cask).count(1) == "1 cask")
        #expect(preferences.noun(for: .formula).count(2) == "2 formulae")
        #expect(preferences.noun(for: .formula).titleCount(1) == "1 Formula")
        #expect(ChartKind.topCasks.title(expert: true) == "Top Casks")
        #expect(ChartKind.topFormulae.title(expert: true) == "Top Formulae")
        #expect(SidebarItem.charts(.formula).title(expert: true) == "Formula Charts")
        #expect(SidebarItem.categories(.cask).title(expert: true) == "Cask Categories")

        // A list of one kind counts in that kind's words; one of both in the everyday word.
        let casks = [SampleData.app("raycast"), SampleData.app("firefox")]
        let jq = SampleData.snapshot.apps[.formula("jq")]
        #expect(preferences.noun(forKindsOf: casks).plural == "casks")
        #expect(preferences.noun(forKindsOf: casks + [jq].compactMap { $0 }).plural == "apps")
    }

    @Test func sidebarDestinationsKeepTheirNames() {
        let items: [SidebarItem] = [.discover, .charts(.cask), .charts(.formula), .categories(.cask),
                                    .categories(.formula), .updates, .installed, .otherMacs, .homebrew,
                                    .category(.developerTools, .cask), .category(.developerTools, .formula)]
        for item in items {
            #expect(SidebarItem(id: item.id) == item)
        }
        #expect(Set(items.map(\.id)).count == items.count)
        for unknown in ["commandLineTools", "charts:font", "category:productivity"] {
            #expect(SidebarItem(id: unknown) == nil, "\(unknown)")
        }
    }

    // MARK: Chart periods

    @Test func chartFallsBackToThirtyDaysOnlyWhenAllowed() {
        let model = HopperyModel.preview()
        var snapshot = model.snapshot
        snapshot.analytics[.topCasks]?[.days365] = nil
        model.snapshot = snapshot

        #expect(!model.chart(.topCasks, period: .days365).isEmpty)
        #expect(model.chart(.topCasks, period: .days365, allowsFallback: false).isEmpty)
        #expect(!model.chart(.topCasks, period: .days90, allowsFallback: false).isEmpty)
    }

    // MARK: Did you mean

    private static var searchApps: [CatalogApp] {
        SampleData.apps + [
            cask("proxifier", "Proxifier", category: [.networking], installs: 900),
            cask("firefox@nightly", "Firefox Nightly", category: [.browsers], installs: 60_000),
            cask("slab", "Slab", category: [.business], installs: 100),
        ]
    }

    private func suggestion(for query: String) -> AppID? {
        let candidates = Self.searchApps.map { (app: $0, name: SpellingMatcher.fold($0.name), token: $0.token) }
        return SpellingMatcher(query: query)?.bestMatch(in: candidates)?.id
    }

    @Test func didYouMeanFindsMisspelledNames() {
        #expect(suggestion(for: "raycst") == .cask("raycast"))
        #expect(suggestion(for: "obsidain") == .cask("obsidian"))
        #expect(suggestion(for: "Obsidain ") == .cask("obsidian"))
        #expect(suggestion(for: "visual studoi code") == .cask("visual-studio-code"))
        // One word of a longer name.
        #expect(suggestion(for: "chrme") == .cask("google-chrome"))
    }

    @Test func didYouMeanNeverSuggestsAPieceOfAWord() {
        // "fier" sits inside "Proxifier"; that's no reason to suggest it.
        #expect(suggestion(for: "fier") == nil)
        #expect(suggestion(for: "xqzvwkj") == nil)
        #expect(suggestion(for: "kubernetes operator") == nil)
    }

    @Test func didYouMeanSkipsQueriesTooShortToCorrect() {
        #expect(SpellingMatcher(query: "vlx") == nil)
        #expect(SpellingMatcher(query: "  ") == nil)
    }

    /// Longer queries may be further off, in steps: each length where the allowance changes, and the one before.
    @Test(arguments: [(3, 0), (4, 1), (5, 1), (6, 2), (9, 2), (10, 3)])
    func didYouMeanAllowsMoreEditsForLongerQueries(length: Int, edits: Int) {
        #expect(SpellingMatcher.allowedEdits(forLength: length) == edits)
    }

    @Test func didYouMeanPrefersTheMainAppThenPopularity() {
        // "Firefox Nightly" is as close by its first word and more installed, but a channel variant.
        #expect(suggestion(for: "fierfox") == .cask("firefox"))
        // Slack and Slab are both one edit from "slak"; Slack has more installs.
        #expect(suggestion(for: "slak") == .cask("slack"))
    }

    @Test func editDistanceCountsASwapAsOneEdit() throws {
        // A five-letter query is allowed one edit: "stast" finds Stats only if the swapped "st" counts as one.
        let matcher = try #require(SpellingMatcher(query: "stast"))
        #expect(matcher.maxEdits == 1)
        #expect(suggestion(for: "stast") == .cask("stats"))
    }
}
