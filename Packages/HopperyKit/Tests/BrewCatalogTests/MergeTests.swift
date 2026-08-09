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
                       addedDates: [String: Date] = [:]) -> MergeResult {
        let sources = CatalogSources(
            casks: PackageIndex(packages: casks, renamed: [:]),
            formulae: formulae.map { PackageIndex(packages: $0, renamed: [:]) },
            analytics: analytics, curated: curated, caskFlow: caskFlow, addedDates: addedDates)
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

        #expect(snapshot.analytics[.topCasks]?[.days30]?.map(\.id) == [.cask("beta"), .cask("alpha")],
                "unknown and command line casks are left out of Top Apps")
        #expect(snapshot.analytics[.topFormulae]?[.days30]?.map(\.id) == [.formula("jq"), .cask("codex")])
        #expect(snapshot.analytics[.trending]?[.days30]?.first?.id == .cask("alpha"))
        #expect(snapshot.categoryIndex[.browsers] == [.cask("beta"), .cask("alpha")], "sorted by 30-day installs")
    }

    @Test func renamedTokensBecomeAliases() {
        let sources = CatalogSources(casks: PackageIndex(packages: [Fixtures.cask("new-name")], renamed: ["old-name": "new-name"]))
        let snapshot = CatalogMerger(input: Fixtures.input(), sources: sources).merge().snapshot
        #expect(snapshot.app(.cask("old-name"))?.id == .cask("new-name"))
    }
}
