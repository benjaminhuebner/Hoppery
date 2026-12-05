//
//  ZerobrewParsing.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.10.26.
//

import BrewCore
import Foundation

/// Parsers for zerobrew's plain-text and JSON output.
enum ZerobrewParsing {
    struct ListEntry: Hashable, Sendable {
        let name: String
        let version: String?
    }

    struct OutdatedEntry: Decodable, Hashable, Sendable {
        let name: String
        let installedVersions: [String]
        let currentVersion: String

        enum CodingKeys: String, CodingKey {
            case name
            case installedVersions = "installed_versions"
            case currentVersion = "current_version"
        }
    }

    /// First version with `zb upgrade` (0.2.x only has install/uninstall).
    static let upgradeCommandVersion = "0.3.0"

    /// "zb 0.4.2" → "0.4.2".
    static func parseVersion(_ output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            if let range = line.range(of: #"\d+(\.\d+)+([.+\-][0-9A-Za-z.\-]+)?"#, options: .regularExpression) {
                return String(line[range])
            }
        }
        return nil
    }

    static func supportsUpgradeCommand(_ version: String) -> Bool {
        VersionComparator.compare(version, upgradeCommandVersion) != .orderedAscending
    }

    /// `zb list`: one "name version" per line, or "No formulas installed.".
    static func parseList(_ output: String) -> [ListEntry] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("==>"), !line.hasPrefix("No formulas"),
                  !line.hasPrefix("Warning:"), !line.hasPrefix("warning:"), !line.hasPrefix("error:"),
                  !line.hasPrefix("Info:"), !line.hasPrefix("Note:") else { return nil }
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard let name = parts.first, (try? PackageToken.validated(String(name))) != nil else { return nil }
            return ListEntry(name: String(name), version: parts.count > 1 ? String(parts[1]) : nil)
        }
    }

    /// `zb outdated --json`: `[{"name","installed_versions","current_version"}]`.
    static func parseOutdated(_ output: String) throws -> [OutdatedEntry] {
        guard let start = output.firstIndex(of: "[") else {
            throw BrewError.commandFailed(command: "zb outdated --json", exitCode: 0,
                                          message: String(localized: "Couldn’t read the updates zerobrew found. Try again later.", bundle: #bundle))
        }
        let entries = try JSONDecoder.brew.decode([Lenient<OutdatedEntry>].self, from: Data(output[start...].utf8))
        return entries.compactMap(\.value)
    }

    /// zerobrew stores binary-only casks as kegs named "cask:<token>".
    static func identity(forKegNamed name: String) -> (appID: AppID, token: String, kind: PackageKind) {
        if name.hasPrefix("cask:") {
            let token = String(name.dropFirst("cask:".count))
            return (.cask(token), token, .cask)
        }
        return (.formula(name), name, .formula)
    }

    /// The name zerobrew expects on its command line.
    static func kegName(token: String, kind: PackageKind) -> String {
        switch kind {
        case .formula: return token
        case .cask: return token.hasPrefix("cask:") ? token : "cask:\(token)"
        }
    }
}
