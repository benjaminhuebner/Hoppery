//
//  Housekeeping.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.10.26.
//

import Foundation

// Value types of housekeeping: cleaning up after the package managers and keeping Homebrew in working order
// (`brew doctor`). HopperyModel+Housekeeping.swift decides when each runs.

/// What one cleanup did.
public struct CleanupResult: Sendable, Hashable {
    /// Bytes the package manager reported as freed; nil when it didn't say.
    public var freedBytes: Int64?
    /// Files and folders it removed (Homebrew's "Removing: …" lines, zerobrew's store entries).
    public var removedItems: Int

    public init(freedBytes: Int64?, removedItems: Int = 0) {
        self.freedBytes = freedBytes; self.removedItems = removedItems
    }

    /// The sum of two results; an unknown amount stays unknown only when both are.
    public static func + (lhs: CleanupResult, rhs: CleanupResult) -> CleanupResult {
        let freed: Int64? = lhs.freedBytes == nil && rhs.freedBytes == nil
            ? nil : (lhs.freedBytes ?? 0) + (rhs.freedBytes ?? 0)
        return CleanupResult(freedBytes: freed, removedItems: lhs.removedItems + rhs.removedItems)
    }
}

/// The last cleanup, as Settings shows it ("Last cleaned up 3 days ago, 1.2 GB freed").
public struct CleanupRecord: Codable, Sendable, Hashable {
    public var date: Date
    /// What the package managers reported as freed; nil when none said.
    public var freedBytes: Int64?
    /// Scheduled or after updates, rather than from "Clean Up Now".
    public var automatic: Bool

    public init(date: Date, freedBytes: Int64?, automatic: Bool) {
        self.date = date; self.freedBytes = freedBytes; self.automatic = automatic
    }
}

/// A Homebrew problem Hoppery can't fix silently, shown as a card on the Updates page. Mapped from a few of
/// `brew doctor`'s findings (`HomebrewDoctor`); every other finding only goes to the console.
/// Cases are declared in priority order: what blocks installs first.
public enum HomebrewNotice: String, Codable, Sendable, Hashable, CaseIterable {
    /// Homebrew's folders aren't writable and there is no helper to fix them; "Repair…" asks for the password.
    case repairNeedsPermission
    /// Apple's command line tools are missing. Checked before `brew doctor`, which would bring up macOS's own install
    /// dialog; installed through the helper when possible, otherwise "Install…" asks for the password.
    case developerToolsMissing
    /// The command line developer tools are older than Homebrew supports (`check_clt_minimum_version`).
    case developerToolsOutdated
    /// Xcode is older than Homebrew supports (`check_xcode_minimum_version`).
    case xcodeOutdated
    /// This macOS version is too old for Homebrew (`check_for_unsupported_macos`, tier 3).
    case macOSUnsupported
    /// Homebrew no longer supports Intel Macs (`check_for_unsupported_macos`, tier 3).
    case intelUnsupported

    /// The order the card picks from when there are several.
    public static var priority: [HomebrewNotice] { allCases }

    /// Whether the card offers a button that fixes it.
    public var hasAction: Bool {
        switch self {
        case .repairNeedsPermission, .developerToolsMissing, .developerToolsOutdated: true
        case .xcodeOutdated, .macOSUnsupported, .intelUnsupported: false
        }
    }
}

/// What starts a health check (`PackageBackend.checkHealth`).
public struct HealthCheckRequest: Sendable, Hashable {
    public enum Trigger: String, Sendable, Hashable {
        /// The maintenance pass, at most once a day.
        case scheduled
        /// A Homebrew command failed in a way Hoppery doesn't understand.
        case afterFailure
        /// The user pressed the notice's button.
        case requested
    }

    public var trigger: Trigger
    /// Run the allowed fixes. False only in safe mode.
    public var appliesFixes: Bool
    /// The user asked for the repair, so an admin fix may show the password prompt; otherwise admin fixes run only
    /// through the helper.
    public var allowsAdministratorPrompt: Bool

    public init(trigger: Trigger, appliesFixes: Bool = true, allowsAdministratorPrompt: Bool = false) {
        self.trigger = trigger; self.appliesFixes = appliesFixes
        self.allowsAdministratorPrompt = allowsAdministratorPrompt
    }
}

/// The outcome of a health check.
public struct HealthReport: Sendable, Hashable {
    public var checkedAt: Date
    public var notices: [HomebrewNotice]
    /// What was repaired, for the console ("Removed broken links (brew cleanup --prune-prefix)").
    public var repaired: [String]
    /// Repairs that were tried and failed.
    public var failed: [String]
    /// How many findings were only written to the console.
    public var loggedFindings: Int
    /// Made without repairing anything (safe mode): shown, but never saved to `housekeeping.json`.
    public var isReadOnly: Bool

    public init(checkedAt: Date = .now, notices: [HomebrewNotice] = [], repaired: [String] = [], failed: [String] = [],
                loggedFindings: Int = 0, isReadOnly: Bool = false) {
        self.checkedAt = checkedAt; self.notices = notices; self.repaired = repaired; self.failed = failed
        self.loggedFindings = loggedFindings; self.isReadOnly = isReadOnly
    }

    public var repairedSomething: Bool { !repaired.isEmpty }
}

/// `housekeeping.json`: the last cleanup and health check and what it found. HopperyAgent writes it under the
/// maintenance lock; the app reads it at launch to show what happened while it was closed.
public struct HousekeepingRecord: Codable, Sendable, Hashable {
    public var lastCleanup: CleanupRecord?
    /// The last time the schedule considered a cleanup, even one that didn't run, so a failing cleanup doesn't run on
    /// every pass.
    public var lastCleanupAttempt: Date?
    public var lastHealthCheck: Date?
    public var notices: [HomebrewNotice]
    /// Closed notices without an action; they stay closed while the finding stays.
    public var dismissedNotices: [HomebrewNotice]

    public init(lastCleanup: CleanupRecord? = nil, lastCleanupAttempt: Date? = nil, lastHealthCheck: Date? = nil,
                notices: [HomebrewNotice] = [], dismissedNotices: [HomebrewNotice] = []) {
        self.lastCleanup = lastCleanup; self.lastCleanupAttempt = lastCleanupAttempt
        self.lastHealthCheck = lastHealthCheck; self.notices = notices; self.dismissedNotices = dismissedNotices
    }

    enum CodingKeys: String, CodingKey {
        case lastCleanup, lastCleanupAttempt, lastHealthCheck, notices, dismissedNotices
    }

    /// Lenient: an unknown notice (from a newer version) is dropped, not the whole record.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastCleanup = try? c.decodeIfPresent(CleanupRecord.self, forKey: .lastCleanup)
        lastCleanupAttempt = try? c.decodeIfPresent(Date.self, forKey: .lastCleanupAttempt)
        lastHealthCheck = try? c.decodeIfPresent(Date.self, forKey: .lastHealthCheck)
        notices = c.lenientArray(HomebrewNotice.self, forKey: .notices)
        dismissedNotices = c.lenientArray(HomebrewNotice.self, forKey: .dismissedNotices)
    }

    public static var defaultURL: URL {
        ShellEnvironment.applicationSupportDirectory.appending(path: "housekeeping.json", directoryHint: .notDirectory)
    }

    public static func load(from url: URL) -> HousekeepingRecord {
        guard let data = try? Data(contentsOf: url) else { return HousekeepingRecord() }
        return (try? JSONDecoder.brew.decode(HousekeepingRecord.self, from: data)) ?? HousekeepingRecord()
    }

    public func save(to url: URL) {
        guard let data = try? JSONEncoder.brew.encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

extension OperationReporter {
    /// Reports only into the expert console, for housekeeping that runs without an operation in the window.
    public static let console = OperationReporter { event in
        switch event {
        case .output(let text, .stderr): CommandJournal.output(text, isError: true)
        case .output(let text, .info): CommandJournal.note(text)
        case .output(let text, _): CommandJournal.output(text)
        // The process runner already records command lines, which is all an echo repeats.
        case .echo, .command, .progress, .phase: break
        }
    }
}
