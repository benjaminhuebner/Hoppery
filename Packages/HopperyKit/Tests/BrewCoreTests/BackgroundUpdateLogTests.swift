//
//  BackgroundUpdateLogTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

@testable import BrewCore
import Foundation
import Testing

@Suite("Background update log")
struct BackgroundUpdateLogTests {
    private let url = FileManager.default.temporaryDirectory.appending(path: "background-updates-\(UUID().uuidString).json")

    @Test func keepsNewestFirstAndDropsOldEntries() {
        defer { try? FileManager.default.removeItem(at: url) }
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func record(_ token: String, daysAgo: Double) -> BackgroundUpdateRecord {
            BackgroundUpdateRecord(appID: .cask(token), name: token.capitalized, version: "1.0",
                                   date: now.addingTimeInterval(-daysAgo * 86_400))
        }
        BackgroundUpdateLog.append([record("old", daysAgo: 40), record("firefox", daysAgo: 2)], to: url, now: now)
        BackgroundUpdateLog.append([record("iterm2", daysAgo: 0.5)], to: url, now: now)

        let all = BackgroundUpdateLog.load(since: .distantPast, from: url)
        #expect(all.map(\.appID) == [.cask("iterm2"), .cask("firefox")], "the 40-day-old entry is gone")
        let lastWeek = BackgroundUpdateLog.load(since: now.addingTimeInterval(-86_400), from: url)
        #expect(lastWeek.map(\.appID) == [.cask("iterm2")])
    }

    @Test func aMissingOrBrokenFileIsEmpty() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(BackgroundUpdateLog.load(since: .distantPast, from: url).isEmpty)
        try Data("not json".utf8).write(to: url)
        #expect(BackgroundUpdateLog.load(since: .distantPast, from: url).isEmpty)
    }
}
