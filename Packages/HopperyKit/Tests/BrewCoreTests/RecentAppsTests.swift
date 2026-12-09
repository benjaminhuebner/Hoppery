//
//  RecentAppsTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.12.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite("Just Added and Recently Updated")
struct RecentAppsTests {
    private let now = BrewDate.parse("2026-12-09T12:00:00Z")!
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func app(_ token: String, added: Int? = nil, updated: Int? = nil, deprecated: Bool = false) -> CatalogApp {
        func daysAgo(_ days: Int?) -> Date? { days.map { now.addingTimeInterval(-Double($0) * 24 * 3600) } }
        return CatalogApp(id: .cask(token), kind: .cask, name: token, isDeprecated: deprecated,
                          addedDate: daysAgo(added), updatedDate: daysAgo(updated))
    }

    @Test func addedReachesBackNinetyDaysNewestFirst() {
        let apps = [app("old", added: 400), app("a", added: 30), app("b", added: 2), app("c", added: 89),
                    app("none")]
        let recent = RecentApps(apps: apps, now: now)
        #expect(recent.added.map(\.id.token) == ["b", "a", "c"])
    }

    @Test func updatedLeavesOutWhatIsShownElsewhere() {
        let apps = [app("top", updated: 0), app("new", added: 3, updated: 1), app("x", updated: 5),
                    app("y", updated: 1), app("gone", updated: 0, deprecated: true), app("firefox@beta", updated: 0),
                    app("never")]
        let recent = RecentApps(apps: apps, excluding: [.cask("top")], now: now)
        #expect(recent.added.map(\.id.token) == ["new"])
        #expect(recent.updated.map(\.id.token) == ["y", "x"], "not Top Apps, Just Added, deprecated or variants")
    }

    @Test func sameDayKeepsThePopularOrder() {
        // Most installed first; on one day the times differ, but the more installed app stays first.
        let morning = now.addingTimeInterval(-6 * 3600), evening = now.addingTimeInterval(-1 * 3600)
        let popular = CatalogApp(id: .cask("popular"), kind: .cask, name: "Popular", updatedDate: morning)
        let rare = CatalogApp(id: .cask("rare"), kind: .cask, name: "Rare", updatedDate: evening)
        let sorted = RecentApps.newestFirst([popular, rare, app("undated")], by: \.updatedDate, calendar: utc)
        #expect(sorted.map(\.id.token) == ["popular", "rare", "undated"])
    }

    @Test func limitCapsEachShelf() {
        let apps = (0..<20).map { (day: Int) in app("a\(day)", added: day) }
            + (0..<20).map { (day: Int) in app("u\(day)", updated: day) }
        let recent = RecentApps(apps: apps, limit: 12, now: now)
        #expect(recent.added.count == 12)
        #expect(recent.updated.count == 12)
        #expect(recent.updated.first?.id.token == "u0")
    }
}
