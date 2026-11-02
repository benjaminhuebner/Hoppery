//
//  SyncedSettings.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// The settings shared across the user's Macs in iCloud (`AppListCloud.settings()`), each with the date it last
/// changed. The newer value wins setting by setting, so changes made on two Macs meanwhile don't undo each other.
/// Entries this version can't decode are skipped.
public struct SyncedSettings: Sendable, Equatable, Codable {
    public enum Value: Sendable, Equatable, Codable {
        case bool(Bool)
        case string(String)
        case strings([String])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else {
                self = .strings(try container.decode([String].self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .bool(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .strings(let value): try container.encode(value)
            }
        }
    }

    public struct Entry: Sendable, Equatable, Codable {
        public var value: Value
        public var changedAt: Date

        public init(value: Value, changedAt: Date) {
            self.value = value; self.changedAt = changedAt
        }
    }

    /// The setting's name (`SharedSetting.rawValue`) → its value and date.
    public var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let read = try container.decode([String: Lenient<Entry>].self, forKey: .entries)
        entries = read.compactMapValues(\.value)
    }

    /// Both records in one: of a setting both have, the one changed last.
    public func merging(_ other: SyncedSettings?) -> SyncedSettings {
        guard let other else { return self }
        return SyncedSettings(entries: entries.merging(other.entries) { mine, theirs in
            theirs.changedAt > mine.changedAt ? theirs : mine
        })
    }
}

/// The settings kept the same on all the user's Macs: choices about the store and its updates. Per-Mac state stays
/// local: administrator rights, package managers, taps (offered to the other Macs instead,
/// `HopperyModel.sourcesOnOtherMacs`) and records of what was asked or done on this Mac.
public enum SharedSetting: String, Sendable, CaseIterable {
    case expertMode, autoUpdateApps, autoUpdateHomebrew, autoUpdateZerobrew, autoCleanup,
         dailyHealthCheck, updateFrequency, includeSelfUpdatingApps, autoUpdateExclusions, removeDataByDefault,
         pinnedCategories, pinnedFormulaCategories
}

/// A tap another of the user's Macs has and this one doesn't (from that Mac's entry in iCloud).
public struct OtherMacSource: Hashable, Sendable, Identifiable {
    /// `user/repository`.
    public var name: String
    /// The git address it was cloned from, when it isn't GitHub's default for the name.
    public var remote: String?
    /// The name of the Mac that has it.
    public var macName: String

    public var id: String { name }

    /// What Add Source takes for it.
    public var address: String { remote ?? name }

    public init(name: String, remote: String? = nil, macName: String) {
        self.name = name; self.remote = remote; self.macName = macName
    }
}
