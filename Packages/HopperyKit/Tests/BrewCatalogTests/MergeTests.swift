//
//  MergeTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.08.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

@Suite("Snapshot merge")
struct MergeTests {
    private func merge(_ input: CatalogBuildInput, casks: [HomebrewPackage] = [], formulae: [HomebrewPackage]? = nil,
                       curated: CuratedCatalog = .empty, caskFlow: CaskFlowData = .empty,
                       analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [:],
                       addedDates: [String: Date] = [:], updated: APIUpdated? = nil) -> MergeResult {
        let sources = CatalogSources(
            casks: PackageIndex(packages: casks, renamed: [:]),
            formulae: formulae.map { PackageIndex(packages: $0, renamed: [:]) },
            analytics: analytics, curated: curated, caskFlow: caskFlow, addedDates: addedDates, updated: updated)
        return CatalogMerger(input: input, sources: sources).merge()
    }

    // MARK: Offers and source order

    @Test func formulaOffersFollowSourceOrder() throws {
        let zerobrewFirst = merge(Fixtures.input(), formulae: [Fixtures.formula("jq")]).snapshot
        #expect(try #require(zerobrewFirst.app(.formula("jq"))).offers.map(\.sourceID) == [.zerobrew, .homebrew])

        let homebrewFirst = merge(Fixtures.input(sources: [.homebrew, Fixtures.zerobrewOn]), formulae: [Fixtures.formula("jq")]).snapshot
        let jq = try #require(homebrewFirst.app(.formula("jq")))
        #expect(jq.offers.map(\.sourceID) == [.homebrew, .zerobrew])
        #expect(jq.offers.map(\.kind) == [.formula, .formula])
        #expect(jq.offers.first?.sourceName == "Homebrew")
        #expect(jq.isCommandLine)
    }

    @Test func zerobrewOffersOnlyCasksThatAreCommandLineBinaries() throws {
        let casks = [
            Fixtures.cask("firefox"),
            Fixtures.cask("codex", kinds: ["binary"]),
            Fixtures.cask("ngrok", kinds: ["binary", "zap"]),
            // An app with a command line helper: zerobrew would install only the helper.
            Fixtures.cask("visual-studio-code", kinds: ["app", "binary", "zap"]),
            Fixtures.cask("dotnet-sdk", kinds: ["pkg", "binary"]),
            // zerobrew refuses downloads without a checksum.
            Fixtures.cask("nightly-cli", kinds: ["binary"], version: "latest", skipsChecksum: true),
        ]
        let snapshot = merge(Fixtures.input(), casks: casks).snapshot
        for token in ["firefox", "visual-studio-code", "dotnet-sdk", "nightly-cli"] {
            #expect(try #require(snapshot.app(.cask(token))).offers.map(\.sourceID) == [.homebrew], "\(token)")
        }
        let codex = try #require(snapshot.app(.cask("codex")))
        #expect(codex.offers.map(\.sourceID) == [.zerobrew, .homebrew], "in the user's source order")
        #expect(codex.offers.map(\.kind) == [.cask, .cask])
        #expect(codex.isCommandLine)
        #expect(try #require(snapshot.app(.cask("ngrok"))).offers.map(\.sourceID) == [.zerobrew, .homebrew])

        // A zerobrew too old to report casks (or the previews) keeps them with Homebrew.
        let formulaeOnly = merge(Fixtures.input(capabilities: [.homebrew: [.cask, .formula], .zerobrew: [.formula]]),
                                 casks: casks).snapshot
        #expect(try #require(formulaeOnly.app(.cask("codex"))).offers.map(\.sourceID) == [.homebrew])
    }

    @Test func disabledSourcesAreExcluded() throws {
        var zerobrew = PackageSource.zerobrew
        zerobrew.isEnabled = false
        let snapshot = merge(Fixtures.input(sources: [zerobrew, .homebrew]), formulae: [Fixtures.formula("jq")]).snapshot
        #expect(try #require(snapshot.app(.formula("jq"))).offers.map(\.sourceID) == [.homebrew])

        var homebrew = PackageSource.homebrew
        homebrew.isEnabled = false
        let noBrew = merge(Fixtures.input(sources: [Fixtures.zerobrewOn, homebrew]), casks: [Fixtures.cask("firefox")],
                           formulae: [Fixtures.formula("jq")]).snapshot
        #expect(try #require(noBrew.app(.cask("firefox"))).offers.isEmpty, "kept for lookups, hidden by the model")
        #expect(try #require(noBrew.app(.formula("jq"))).offers.map(\.sourceID) == [.zerobrew])
    }

    @Test func capabilitiesLimitOffers() throws {
        let input = Fixtures.input(capabilities: [.homebrew: [.cask], .zerobrew: []])
        let snapshot = merge(input, formulae: [Fixtures.formula("jq")]).snapshot
        #expect(try #require(snapshot.app(.formula("jq"))).offers.isEmpty)
    }

    @Test func fontsAndDisabledCasksAreExcluded() {
        let snapshot = merge(Fixtures.input(), casks: [
            Fixtures.cask("font-fira-code", kinds: ["font"]),
            Fixtures.cask("old-app", disabled: true),
            Fixtures.cask("legacy", deprecated: true),
        ]).snapshot
        #expect(snapshot.app(.cask("font-fira-code")) == nil)
        #expect(snapshot.app(.cask("old-app")) == nil)
        #expect(snapshot.app(.cask("legacy"))?.isDeprecated == true, "deprecated casks stay, flagged")
        #expect(snapshot.app(.cask("legacy"))?.retirement == Retirement(reason: nil, isDisabled: false))
        #expect(snapshot.app(.cask("font-fira-code"))?.retirement == nil)
    }

    // MARK: Metadata

    @Test func metadataPrecedenceAndBundleIdentifiers() throws {
        let curated = CuratedCatalog(
            apps: ["cask:alpha": CuratedEntry(subtitle: "Curated alpha", description: "Long text", categories: [.writing],
                                              developer: "Alpha Inc.", bundleIdentifier: "com.curated.alpha",
                                              isOpenSource: true, editorsNote: "Note")],
            categories: ["cask:beta": [.finance]],
            bundleIdentifiers: ["cask:beta": "com.bulk.beta"])
        let caskFlow = CaskFlowData(
            categories: ["beta": [.utilities], "gamma": [.games]],
            identities: ["gamma": [.init(bundleName: "Helper.app", bundleIdentifier: "com.gamma.helper"),
                                   .init(bundleName: "Gamma.app", bundleIdentifier: "com.gamma.app")]])
        let snapshot = merge(Fixtures.input(), casks: [
            Fixtures.cask("alpha", quit: ["com.quit.alpha"]),
            Fixtures.cask("beta", quit: ["com.quit.beta"]),
            Fixtures.cask("gamma", desc: "a web browser for testing."),
            Fixtures.cask("delta", desc: "macOS utility to manage passwords and encrypt files."),
        ], curated: curated, caskFlow: caskFlow).snapshot

        let alpha = try #require(snapshot.app(.cask("alpha")))
        #expect(alpha.subtitle == "Curated alpha")
        #expect(alpha.longDescription == "Long text")
        #expect(alpha.categories == [.writing])
        #expect(alpha.developer == "Alpha Inc.")
        #expect(alpha.bundleIdentifier == "com.curated.alpha")
        #expect(alpha.isOpenSource == true)
        #expect(alpha.editorsNote == "Note")

        let beta = try #require(snapshot.app(.cask("beta")))
        #expect(beta.categories == [.finance], "curated bulk map beats CaskFlow")
        #expect(beta.bundleIdentifier == "com.bulk.beta")
        #expect(beta.developer == nil)

        let gamma = try #require(snapshot.app(.cask("gamma")))
        #expect(gamma.categories == [.games], "CaskFlow beats the keyword heuristic")
        #expect(gamma.bundleIdentifier == "com.gamma.app", "identity matching the app artifact wins")
        #expect(gamma.subtitle == "A web browser for testing")

        let delta = try #require(snapshot.app(.cask("delta")))
        #expect(delta.categories.first == .security, "keyword heuristic as last resort")
        #expect(delta.subtitle == "macOS utility to manage passwords and encrypt files", "macOS isn't capitalized")
    }

    @Test func duplicateCategoriesListAnAppOnce() throws {
        let curated = CuratedCatalog(apps: ["cask:lumen": CuratedEntry(categories: [
            AppCategory(rawValue: "utilities"), AppCategory(rawValue: "Utilities"), .productivity, .utilities,
        ])])
        let snapshot = merge(Fixtures.input(), casks: [Fixtures.cask("lumen")], curated: curated).snapshot
        #expect(snapshot.app(.cask("lumen"))?.categories == [.utilities, .productivity])
        #expect(snapshot.categoryIndex[.utilities] == [.cask("lumen")])
        #expect(snapshot.categoryIndex[.productivity] == [.cask("lumen")])
        #expect(CatalogMerger.distinct([.games, .ai, .games, AppCategory(rawValue: "AI")]) == [.games, .ai])
    }

    @Test func iconURLsRespectIconTokens() throws {
        let casks = [Fixtures.cask("alpha"), Fixtures.cask("beta")]
        let all = merge(Fixtures.input(), casks: casks).snapshot
        #expect(all.app(.cask("alpha"))?.iconURL == HopperyAPI.caskFlowIconURL(token: "alpha"))

        let curated = CuratedCatalog(iconTokens: ["alpha"])
        let limited = merge(Fixtures.input(), casks: casks, curated: curated).snapshot
        #expect(limited.app(.cask("alpha"))?.iconURL == HopperyAPI.caskFlowIconURL(token: "alpha"))
        #expect(limited.app(.cask("beta"))?.iconURL == nil)

        // An older curated (seed) list doesn't hide icons CaskFlow's live list knows about.
        let both = merge(Fixtures.input(), casks: casks, curated: curated, caskFlow: CaskFlowData(iconTokens: ["beta"])).snapshot
        #expect(both.app(.cask("alpha"))?.iconURL == HopperyAPI.caskFlowIconURL(token: "alpha"))
        #expect(both.app(.cask("beta"))?.iconURL == HopperyAPI.caskFlowIconURL(token: "beta"))

        let formulae = merge(Fixtures.input(), formulae: [Fixtures.formula("jq")]).snapshot
        #expect(formulae.app(.formula("jq"))?.iconURL == nil, "no CaskFlow icons for formulae")
    }

    @Test func analyticsInstallsAddedDatesAndIndexes() throws {
        let analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [
            .caskInstall: [
                .days30: AnalyticsTable(rows: [.init(token: "codex", rank: 1, count: 9_000),
                                               .init(token: "beta", rank: 2, count: 5_000),
                                               .init(token: "alpha", rank: 3, count: 1_000),
                                               .init(token: "missing", rank: 4, count: 900)], totalCount: 100_000),
                .days365: AnalyticsTable(rows: [.init(token: "beta", rank: 1, count: 60_000),
                                                .init(token: "alpha", rank: 2, count: 1_000)], totalCount: 1_200_000),
            ],
            .installOnRequest: [
                .days30: AnalyticsTable(rows: [.init(token: "jq", rank: 1, count: 20_000)], totalCount: 1_000_000),
            ],
        ]
        let added = try #require(ISODate.parse("2025-06-02T10:00:00Z"))
        let result = merge(Fixtures.input(),
                           casks: [Fixtures.cask("alpha", desc: "Web browser"), Fixtures.cask("beta", desc: "Web browser"),
                                   Fixtures.cask("codex", kinds: ["binary"])],
                           formulae: [Fixtures.formula("jq")], analytics: analytics, addedDates: ["alpha": added])
        let snapshot = result.snapshot
        #expect(snapshot.app(.cask("beta"))?.installs30d == 5_000)
        #expect(snapshot.app(.formula("jq"))?.installs30d == 20_000)
        #expect(snapshot.app(.cask("alpha"))?.addedDate == added)
        #expect(snapshot.app(.cask("alpha"))?.updatedDate == nil, "no updated.json")

        #expect(snapshot.analytics[.topCasks]?[.days30]?.map(\.id) == [.cask("beta"), .cask("alpha")],
                "unknown and command line casks are left out of Top Apps")
        #expect(snapshot.analytics[.topFormulae]?[.days30]?.map(\.id) == [.formula("jq"), .cask("codex")])
        #expect(snapshot.analytics[.trending]?[.days30]?.first?.id == .cask("alpha"))
        #expect(snapshot.categoryIndex[.browsers] == [.cask("beta"), .cask("alpha")], "sorted by 30-day installs")
    }

    @Test func editorialDropsUnknownAppsAndResolvesAliases() throws {
        let curated = CuratedCatalog(
            collections: [
                EditorialCollection(id: "c1", title: "One", appIDs: [.cask("alpha"), .cask("nope"), .cask("old-lumen")]),
                EditorialCollection(id: "c2", title: "Empty", appIDs: [.cask("nope")]),
            ],
            stories: [FeaturedStory(id: "s1", eyebrow: "NEW", title: "Story", appIDs: [.formula("missing"), .cask("alpha")])])
        let sources = CatalogSources(
            casks: PackageIndex(packages: [Fixtures.cask("alpha"), Fixtures.cask("lumen")], renamed: ["old-lumen": "lumen"]),
            curated: curated)
        let snapshot = CatalogMerger(input: Fixtures.input(), sources: sources).merge().snapshot
        #expect(snapshot.collections.map(\.id) == ["c1"])
        #expect(snapshot.collections.first?.appIDs == [.cask("alpha"), .cask("lumen")])
        #expect(snapshot.stories.first?.appIDs == [.cask("alpha")])
        #expect(snapshot.app(.cask("old-lumen"))?.id == .cask("lumen"), "a renamed token is an alias")
    }

    @Test func subtitleCleanup() {
        #expect(CatalogMerger.cleanedSubtitle("web browser.") == "Web browser")
        #expect(CatalogMerger.cleanedSubtitle("macOS menu bar app") == "macOS menu bar app")
        #expect(CatalogMerger.cleanedSubtitle("Loading...") == "Loading...")
        #expect(CatalogMerger.cleanedSubtitle("   ") == nil)
    }

    // MARK: New versions

    @Test func updatedDatesFollowTheirSide() throws {
        let cask = try #require(ISODate.parse("2026-12-08T23:53:24Z"))
        let formula = try #require(ISODate.parse("2026-12-01T10:00:00Z"))
        // The same name on both sides: a cask's date never goes to the formula of that name, or the other way round.
        let updated = APIUpdated(updatedAt: formula, days: 30, casks: ["alpha": cask, "jq": cask],
                                 formulae: ["jq": formula])
        let snapshot = merge(Fixtures.input(), casks: [Fixtures.cask("alpha"), Fixtures.cask("beta")],
                             formulae: [Fixtures.formula("jq")], updated: updated).snapshot
        #expect(snapshot.app(.cask("alpha"))?.updatedDate == cask)
        #expect(snapshot.app(.cask("beta"))?.updatedDate == nil)
        #expect(snapshot.app(.formula("jq"))?.updatedDate == formula)
    }

    @Test func updatedFileDecodes() throws {
        let json = Data("""
        {"updatedAt":"2026-12-09T04:41:00Z","days":30,"casks":{"firefox":"2026-12-08T23:53:24Z"},
         "formulae":{"python@3.13":"2026-12-01T10:00:00Z"}}
        """.utf8)
        let file = try JSONDecoder.brew.decode(APIUpdated.self, from: json)
        #expect(file.casks["firefox"] == ISODate.parse("2026-12-08T23:53:24Z"))
        #expect(file.formulae["python@3.13"] == ISODate.parse("2026-12-01T10:00:00Z"))
    }
}
