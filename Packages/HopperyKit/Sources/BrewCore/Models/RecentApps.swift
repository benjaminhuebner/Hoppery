//
//  RecentApps.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.12.26.
//

import Foundation

/// The apps of a list that Homebrew got most recently, and those with the newest versions: the shelves under a
/// category's top row.
public struct RecentApps: Sendable {
    /// Just Added reaches back this far.
    public static let newWindow: TimeInterval = 90 * 24 * 3600

    /// Apps Homebrew added within `newWindow`, newest first.
    public let added: [CatalogApp]
    /// Apps with a new version, newest first, none of `added`.
    public let updated: [CatalogApp]

    /// - Parameters:
    ///   - apps: most installed first; that order decides between apps of the same day.
    ///   - excluding: apps shown above the shelves.
    public init(apps: [CatalogApp], excluding: Set<AppID> = [], limit: Int = 12, now: Date = .now) {
        let candidates = apps.filter { !excluding.contains($0.id) && !$0.isDeprecated && !$0.isChannelVariant }
        let since = now.addingTimeInterval(-Self.newWindow)
        let added = Array(Self.newestFirst(candidates.filter { ($0.addedDate ?? .distantPast) > since },
                                           by: \.addedDate).prefix(limit))
        let addedIDs = Set(added.map(\.id))
        self.added = added
        self.updated = Array(Self.newestFirst(candidates.filter { $0.updatedDate != nil && !addedIDs.contains($0.id) },
                                              by: \.updatedDate).prefix(limit))
    }

    /// Newest first by the day of `date`; apps of the same day, and those without a date (last), keep their order.
    public static func newestFirst(_ apps: [CatalogApp], by date: KeyPath<CatalogApp, Date?>,
                                   calendar: Calendar = .current) -> [CatalogApp] {
        apps.enumerated().sorted { lhs, rhs in
            let left = lhs.element[keyPath: date].map(calendar.startOfDay) ?? .distantPast
            let right = rhs.element[keyPath: date].map(calendar.startOfDay) ?? .distantPast
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
    }
}
