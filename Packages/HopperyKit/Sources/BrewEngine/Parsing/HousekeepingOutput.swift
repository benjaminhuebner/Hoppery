//
//  HousekeepingOutput.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.10.26.
//

import BrewCore
import Foundation

/// Reads what `brew cleanup`, `brew autoremove --dry-run` and `zb gc` print.
enum HousekeepingOutput {
    /// `brew cleanup` (or `--dry-run`): the amount from its "This operation has freed (would free) approximately
    /// 666.6MB of disk space." line, and how many "Removing: …" / "Would remove: …" lines it printed. Homebrew prints
    /// no amount when it freed nothing, so a run without one freed 0 bytes.
    static func homebrewCleanup(_ output: String) -> CleanupResult {
        var freed: Int64 = 0
        var removed = 0
        for line in lines(output) {
            if line.hasPrefix("Removing: ") || line.hasPrefix("Would remove: ") || line.hasPrefix("Pruning ")
                || line.hasPrefix("Would prune ") {
                removed += 1
            }
            if let match = line.firstMatch(of: #/This operation (?:has freed|would free) approximately ([0-9][0-9.,]*)\s*([KMGT]?B)/#) {
                freed = bytes(String(match.output.1), unit: String(match.output.2)) ?? freed
            }
        }
        return CleanupResult(freedBytes: freed, removedItems: removed)
    }

    /// The formulae `brew autoremove --dry-run` lists: a "Would autoremove 2 unneeded formulae:" heading, then one
    /// full name per line. Nothing printed means nothing to remove.
    static func autoremoveCandidates(_ output: String) -> [String] {
        var names: [String] = []
        var inList = false
        for line in lines(output) {
            if line.contains(#/(?:Would autoremove|Autoremoving) \d+ unneeded formula/#) {
                inList = true
                continue
            }
            guard inList else { continue }
            if line.hasPrefix("==>") || line.hasPrefix("Warning:") || line.hasPrefix("Error:") {
                inList = false
                continue
            }
            if (try? PackageToken.validated(line)) == line { names.append(line) }
        }
        return names
    }

    /// What `brew uninstall` removed, from its "Uninstalling /opt/homebrew/Cellar/jq/1.8.1... (19 files, 1.2MB)" lines.
    static func uninstalled(_ output: [String]) -> CleanupResult {
        var freed: Int64 = 0
        var removed = 0
        for line in output.map({ ANSI.strip($0).trimmingCharacters(in: .whitespaces) }) where line.hasPrefix("Uninstalling ") {
            removed += 1
            if let match = line.firstMatch(of: #/\((?:[0-9,]+ files?, )?([0-9][0-9.,]*)([KMGT]?B)\)\s*$/#) {
                freed += bytes(String(match.output.1), unit: String(match.output.2)) ?? 0
            }
        }
        return CleanupResult(freedBytes: freed, removedItems: removed)
    }

    /// `zb gc` (zerobrew 0.4) has no documented output format, so this reads it leniently: an amount ("freed 12.3 MB",
    /// "Reclaimed 4 MiB") and a count of removed entries ("Removed 3 store entries"). Without an amount, the freed
    /// size is unknown (nil), not zero.
    static func zerobrewGarbageCollection(_ output: String) -> CleanupResult {
        var freed: Int64?
        var removed = 0
        for line in lines(output) {
            let lower = line.lowercased()
            if lower.contains("freed") || lower.contains("reclaimed") || lower.contains("removed"),
               let match = line.firstMatch(of: #/([0-9][0-9.,]*)\s*([KMGT]i?B|bytes?|B)\b/#),
               let value = bytes(String(match.output.1), unit: String(match.output.2)) {
                freed = (freed ?? 0) + value
            }
            if lower.contains("removed") || lower.contains("deleted"),
               let match = lower.firstMatch(of: #/(\d+)\s+(?:unreferenced\s+)?(?:store\s+)?(?:entr(?:y|ies)|items?|packages?)/#) {
                removed += Int(match.output.1) ?? 0
            }
        }
        return CleanupResult(freedBytes: freed, removedItems: removed)
    }

    /// "666.6", "MB" → 666 600 000. Homebrew counts in thousands; binary units (`MiB`) count in 1024s.
    static func bytes(_ number: String, unit: String) -> Int64? {
        guard let value = Double(number.replacingOccurrences(of: ",", with: "")) else { return nil }
        return Int64(BrewOutputParser.byteCount(value, unit: unit).rounded())
    }

    private static func lines(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline)
            .map { ANSI.strip(String($0)).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
