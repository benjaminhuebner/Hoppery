//
//  HomebrewAnalytics.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.08.26.
//

import BrewCore
import Foundation

/// One analytics list (e.g. cask installs over 30 days), normalized.
struct AnalyticsTable: Codable, Sendable, Hashable {
    struct Row: Codable, Sendable, Hashable {
        var token: String
        var rank: Int
        var count: Int
    }

    /// Rows for official-tap packages only, in the server's order (most installs first).
    var rows: [Row]
    /// Installs across everything the list covers, including third-party taps.
    var totalCount: Int

    static let empty = AnalyticsTable(rows: [], totalCount: 0)

    var countsByToken: [String: Int] {
        Dictionary(rows.map { ($0.token, $0.count) }, uniquingKeysWith: { first, _ in first })
    }
}

enum AnalyticsEndpoint: String, Sendable {
    case caskInstall = "cask-install"
    case installOnRequest = "install-on-request"

    func url(_ period: ChartPeriod) -> URL {
        URL(string: "https://formulae.brew.sh/api/analytics/\(rawValue)/\(period.rawValue).json")!
    }
}

enum HomebrewAnalytics {
    private struct Document: Decodable {
        var totalCount: Int?
        var items: [Lenient<Item>]
        enum CodingKeys: String, CodingKey {
            case items
            case totalCount = "total_count"
        }
    }

    private struct Item: Decodable {
        var token: String
        var rank: Int
        var count: Int

        enum CodingKeys: String, CodingKey { case number, cask, formula, count }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let token = (try? c.decodeIfPresent(String.self, forKey: .cask))
                    ?? (try? c.decodeIfPresent(String.self, forKey: .formula)) else {
                throw DecodingError.keyNotFound(CodingKeys.cask, .init(codingPath: c.codingPath, debugDescription: "No package name"))
            }
            self.token = token
            rank = (try? c.decodeIfPresent(Int.self, forKey: .number)) ?? 0
            count = HomebrewAnalytics.number(c, .count).map { Int($0) } ?? 0
        }
    }

    /// Analytics counts are strings with thousands separators ("437,255"); tolerate plain numbers too.
    fileprivate static func number<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Double? {
        if let string = try? c.decodeIfPresent(String.self, forKey: key) { return parseCount(string) }
        if let value = try? c.decodeIfPresent(Double.self, forKey: key) { return value }
        return nil
    }

    static func parseCount(_ string: String) -> Double? {
        let cleaned = string.filter { $0 != "," && $0 != "_" && $0 != " " && $0 != "\u{202F}" && $0 != "\u{00A0}" }
        return Double(cleaned)
    }

    static func decode(_ data: Data) throws -> AnalyticsTable {
        let document = try JSONDecoder.brew.decode(Document.self, from: data)
        var rows: [AnalyticsTable.Row] = []
        rows.reserveCapacity(document.items.count)
        var sum = 0
        var seen = Set<String>()
        for item in document.items.compactMap(\.value) {
            sum += item.count
            // Third-party taps show up as "user/tap/token"; they aren't in the API's package lists.
            guard !item.token.contains("/"), seen.insert(item.token).inserted else { continue }
            rows.append(.init(token: item.token, rank: item.rank, count: item.count))
        }
        return AnalyticsTable(rows: rows, totalCount: max(document.totalCount ?? 0, sum))
    }

    /// Apps whose share of installs over the last 30 days grew the most compared to the last year;
    /// `growth` = (30d share) ÷ (365d share).
    ///
    /// Ranked by `ln(growth) × √installs30d`: growth alone ties every brand-new app at ≈12× (the year window only
    /// covers its first month), so volume decides between them.
    static func trending(recent: AnalyticsTable, year: AnalyticsTable, include: (String) -> Bool) -> [AnalyticsEntry] {
        let minimumInstalls = 300
        let limit = 100
        guard recent.totalCount > 0, year.totalCount > 0 else { return [] }
        let yearCounts = year.countsByToken
        var scored: [(row: AnalyticsTable.Row, growth: Double, score: Double)] = []
        for row in recent.rows where row.count >= minimumInstalls && include(row.token) {
            // The 365-day window contains the last 30 days, so a brand-new app has count365 ≈ count30.
            let yearCount = max(yearCounts[row.token] ?? row.count, row.count)
            let recentShare = Double(row.count) / Double(recent.totalCount)
            let yearShare = Double(yearCount) / Double(year.totalCount)
            guard yearShare > 0 else { continue }
            let growth = recentShare / yearShare
            if growth > 1 { scored.append((row, growth, log(growth) * Double(row.count).squareRoot())) }
        }
        scored.sort { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.row.count > rhs.row.count
        }
        return scored.prefix(limit).enumerated().map { index, item in
            AnalyticsEntry(id: .cask(item.row.token), rank: index + 1, count: item.row.count,
                           growth: (item.growth * 100).rounded() / 100)
        }
    }
}
