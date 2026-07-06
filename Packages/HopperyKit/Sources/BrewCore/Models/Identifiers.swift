//
//  Identifiers.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import Foundation

/// What kind of thing a package is.
/// - `cask`: a Mac app distributed through Homebrew casks (GUI).
/// - `formula`: a command line tool (Homebrew/zerobrew formula).
public enum PackageKind: String, Codable, Sendable, CaseIterable, Hashable {
    case cask
    case formula
}

/// Canonical, source-independent identity of a catalog entry.
///
/// Format: `"<kind>:<token>"`, e.g. `cask:firefox`, `formula:wget`, `cask:openai/tools/openai`.
/// Two offers that resolve to the same `AppID` are the same app and are shown once.
public struct AppID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(kind: PackageKind, token: String) {
        self.rawValue = "\(kind.rawValue):\(token.lowercased())"
    }

    public static func cask(_ token: String) -> AppID { AppID(kind: .cask, token: token) }
    public static func formula(_ token: String) -> AppID { AppID(kind: .formula, token: token) }

    /// `.formula` for `formula:…`, else `.cask`.
    public var kind: PackageKind {
        let prefix = rawValue.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        return PackageKind(rawValue: prefix) ?? .cask
    }

    /// The token without the kind prefix (cask token or formula name).
    public var token: String {
        guard let idx = rawValue.firstIndex(of: ":") else { return rawValue }
        return String(rawValue[rawValue.index(after: idx)...])
    }

    public var description: String { rawValue }

    public static func < (lhs: AppID, rhs: AppID) -> Bool { lhs.rawValue < rhs.rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// Which kind of backend a source is.
public enum SourceKind: String, Codable, Sendable, CaseIterable, Hashable {
    /// zerobrew (https://github.com/zerobrewhq/zerobrew) — fast Homebrew-compatible installer.
    case zerobrew
    /// Homebrew (https://brew.sh), with the third-party taps on this Mac.
    case homebrew

    /// Display name for the kind itself ("Homebrew", "zerobrew").
    public var displayName: String {
        switch self {
        case .homebrew: "Homebrew"
        case .zerobrew: "zerobrew"
        }
    }

    /// The package manager's source (`zerobrew`, `homebrew`).
    public var sourceID: SourceID { SourceID(rawValue: rawValue) }
}

/// Stable identifier of a configured source: `"zerobrew"` or `"homebrew"`.
public struct SourceID: Hashable, Codable, Sendable, CustomStringConvertible, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let zerobrew = SourceID(rawValue: "zerobrew")
    public static let homebrew = SourceID(rawValue: "homebrew")

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}
