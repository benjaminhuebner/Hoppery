//
//  BackgroundUpdateLog.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Foundation

/// An app HopperyAgent updated while Hoppery was closed.
public struct BackgroundUpdateRecord: Codable, Sendable, Hashable, Identifiable {
    public var appID: AppID
    public var name: String
    /// The version installed afterwards, when known.
    public var version: String?
    public var date: Date

    public var id: AppID { appID }

    public init(appID: AppID, name: String, version: String?, date: Date) {
        self.appID = appID; self.name = name; self.version = version; self.date = date
    }
}

/// `~/Library/Application Support/Hoppery/background-updates.json`: written by HopperyAgent, read by the app.
/// The agent writes it only while it holds the maintenance lock (`MaintenanceLock`), so two writers never overlap.
enum BackgroundUpdateLog {
    static let maximumAge: TimeInterval = 30 * 86_400
    static let maximumCount = 200

    static var url: URL {
        ShellEnvironment.applicationSupportDirectory.appending(path: "background-updates.json", directoryHint: .notDirectory)
    }

    /// Records newer than `since`, newest first.
    static func load(since: Date, from url: URL = url) -> [BackgroundUpdateRecord] {
        read(url).filter { $0.date > since }.sorted { $0.date > $1.date }
    }

    /// Adds records and drops those older than 30 days (at most 200 are kept).
    static func append(_ records: [BackgroundUpdateRecord], to url: URL = url, now: Date = .now) {
        guard !records.isEmpty else { return }
        let kept = (read(url) + records)
            .filter { now.timeIntervalSince($0.date) < maximumAge }
            .sorted { $0.date > $1.date }
            .prefix(maximumCount)
        guard let data = try? JSONEncoder.brew.encode(Array(kept)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func read(_ url: URL) -> [BackgroundUpdateRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder.brew.decode([BackgroundUpdateRecord].self, from: data)) ?? []
    }
}
