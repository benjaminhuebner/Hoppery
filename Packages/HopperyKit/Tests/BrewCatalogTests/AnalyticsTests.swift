//
//  AnalyticsTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

@Suite("Analytics")
struct AnalyticsTests {
    @Test func parsesCountsWithThousandsSeparators() {
        #expect(HomebrewAnalytics.parseCount("437,255") == 437_255)
        #expect(HomebrewAnalytics.parseCount("1,234,567") == 1_234_567)
        #expect(HomebrewAnalytics.parseCount("12") == 12)
        #expect(HomebrewAnalytics.parseCount("16.67") == 16.67)
        #expect(HomebrewAnalytics.parseCount("n/a") == nil)
    }

    @Test func decodesCaskListAndSkipsThirdPartyTaps() throws {
        let json = #"""
        {"category":"cask_install","total_items":4,"start_date":"2026-07-03","end_date":"2026-08-02","total_count":2623716,
         "items":[{"number":1,"cask":"codex","count":"437,255","percent":"16.67"},
                  {"number":2,"cask":"android-platform-tools","count":"83,464","percent":"3.18"},
                  {"number":3,"cask":"htahaozlu/context-bar/context-bar","count":"1","percent":"0"},
                  {"number":4,"count":"5","percent":"0"}]}
        """#
        let table = try HomebrewAnalytics.decode(Data(json.utf8))
        #expect(table.rows.map(\.token) == ["codex", "android-platform-tools"])
        #expect(table.rows[0].count == 437_255)
        #expect(table.rows[1].rank == 2)
        #expect(table.totalCount == 2_623_716)
        #expect(table.countsByToken["codex"] == 437_255)
    }

    @Test func decodesFormulaListWithNumericCounts() throws {
        let json = #"{"items":[{"number":1,"formula":"gh","count":309563,"percent":3.47}]}"#
        let table = try HomebrewAnalytics.decode(Data(json.utf8))
        #expect(table.rows.first?.token == "gh")
        #expect(table.rows.first?.count == 309_563)
        #expect(table.totalCount == 309_563, "falls back to the sum when total_count is missing")
    }

    @Test func trendingRanksGrowingAppsAndStoresGrowth() throws {
        // Year: 1,200,000 installs in total; month: 100,000 (a 12th).
        let year = AnalyticsTable(rows: [
            .init(token: "steady", rank: 1, count: 120_000),
            .init(token: "rising", rank: 2, count: 12_000),
            .init(token: "tiny", rank: 3, count: 1_000),
            .init(token: "fading", rank: 4, count: 60_000),
            .init(token: "excluded", rank: 5, count: 1_000),
        ], totalCount: 1_200_000)
        let month = AnalyticsTable(rows: [
            .init(token: "steady", rank: 1, count: 10_000),   // same share → growth 1, not trending
            .init(token: "rising", rank: 2, count: 3_000),     // 3 % vs 1 % → growth 3
            .init(token: "new", rank: 3, count: 2_000),        // not in the year list → brand new
            .init(token: "fading", rank: 4, count: 2_000),
            .init(token: "tiny", rank: 5, count: 250),      // below 300 installs
            .init(token: "excluded", rank: 6, count: 5_000),
        ], totalCount: 100_000)

        let trending = HomebrewAnalytics.trending(recent: month, year: year) { $0 != "excluded" }
        #expect(trending.map(\.id) == [.cask("new"), .cask("rising")])
        #expect(trending.map(\.rank) == [1, 2])
        let rising = try #require(trending.first { $0.id == .cask("rising") })
        #expect(rising.growth == 3)
        #expect(rising.count == 3_000)
        let new = try #require(trending.first)
        #expect(new.growth == 12, "a brand-new app's year count equals its month count")
    }

    @Test func trendingNeedsBothPeriods() {
        let month = AnalyticsTable(rows: [.init(token: "a", rank: 1, count: 1_000)], totalCount: 1_000)
        #expect(HomebrewAnalytics.trending(recent: month, year: .empty) { _ in true }.isEmpty)
    }
}
