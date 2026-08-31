//
//  BrewOutputParser+Frames.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.08.26.
//

import BrewCore
import Foundation

// Recognition of progress-bar frames. Stateless: it only looks at one line and at which tool printed it.
extension BrewOutputParser {
    struct Frame {
        var key: String
        var display: String
        var bytes: (done: Double, total: Double?)?
        var stage: Stage
        var isFinal: Bool
        var failed: Bool
    }

    enum Stage: Int, Comparable, Sendable {
        case downloading, verifying, unpacking, linking, postInstall, done
        static func < (lhs: Stage, rhs: Stage) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct Item: Sendable {
        var done: Double = 0
        var total: Double?
        var stage: Stage = .downloading
        var finished = false
        /// Homebrew's own API refresh ("JSON API packages…") isn't part of the package download.
        var counts = true
    }

    private static let brewSpinner: Set<Unicode.Scalar> = ["⠋", "⠙", "⠚", "⠞", "⠖", "⠦", "⠴", "⠲", "⠳", "⠓"]
    private static let zbSpinner: Set<Unicode.Scalar> = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
    private static let checkMark: Unicode.Scalar = "\u{2714}"   // ✔ (Homebrew, followed by U+FE0E)
    private static let crossMark: Unicode.Scalar = "\u{2718}"   // ✘
    private static let zbCheck: Unicode.Scalar = "\u{2713}"     // ✓
    private static let zbCross: Unicode.Scalar = "\u{2717}"     // ✗
    private static let brewDownloadPhases = ["Preparing", "Downloading", "Downloaded", "Verifying", "Verified",
                                             "Extracting", "Extracted"]

    func parseFrame(_ text: String) -> Frame? {
        switch tool {
        case .homebrew: parseBrewFrame(text)
        case .zerobrew: parseZerobrewFrame(text)
        }
    }

    /// `⠙ Cask firefox (160.0) ######    Downloading  45.2MB/140.0MB` or `✔︎ Bottle jq (1.8.1)  Downloaded 1.1MB/1.1MB`.
    private func parseBrewFrame(_ text: String) -> Frame? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.unicodeScalars.first else { return nil }
        let isSpinner = Self.brewSpinner.contains(first)
        let isDone = first == Self.checkMark
        let isFailed = first == Self.crossMark
        guard isSpinner || isDone || isFailed else { return nil }

        var scalars = trimmed.unicodeScalars.dropFirst()
        if scalars.first == "\u{FE0E}" || scalars.first == "\u{FE0F}" { scalars = scalars.dropFirst() }
        let rest = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }

        let key = Self.brewItemKey(rest)
        let tail = String(rest.dropFirst(key.count))
        let phaseWord = Self.brewDownloadPhases.first { tail.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }
        let bytes = Self.byteProgress(in: tail)

        var stage: Stage = .downloading
        switch phaseWord {
        case "Downloaded", "Verifying", "Verified": stage = .verifying
        case "Extracting", "Extracted": stage = .unpacking
        default: break
        }

        var display = (isDone ? "✔︎" : isFailed ? "✘" : String(first)) + " " + key
        if let phaseWord { display += "  " + phaseWord }
        if let bytesText = Self.byteText(in: tail) { display += " " + bytesText }
        return Frame(key: key, display: display, bytes: bytes, stage: stage,
                     isFinal: isDone || isFailed, failed: isFailed)
    }

    /// "Cask firefox (160.0)" — up to the version's closing parenthesis, else up to a column gap or the bar.
    static func brewItemKey(_ rest: String) -> String {
        if let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            return String(rest[...close])
        }
        var end = rest.endIndex
        if let gap = rest.range(of: "  ") { end = min(end, gap.lowerBound) }
        if let bar = rest.range(of: " #") { end = min(end, bar.lowerBound) }
        return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
    }

    /// `    jq               ━━━━━━━━━╸━━━━   1.23 MiB/4.56 MiB   2s`, `    jq               ⠙ unpacking...`,
    /// `    jq               ✓ installed` (indicatif bars, 4-space indent, name padded to 16).
    private func parseZerobrewFrame(_ text: String) -> Frame? {
        guard text.hasPrefix("    ") else { return nil }
        let body = text.dropFirst(4)
        guard let first = body.unicodeScalars.first, first != "•", first != "○",
              !first.properties.isWhitespace else { return nil }
        let parts = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }
        let name = String(parts[0])
        var tail = parts[1].trimmingCharacters(in: .whitespaces)
        guard let lead = tail.unicodeScalars.first else { return nil }

        if let bytes = Self.byteProgress(in: tail) {
            let display = "\(name)  " + (Self.byteText(in: tail) ?? tail)
            return Frame(key: name, display: display, bytes: bytes, stage: .downloading, isFinal: false, failed: false)
        }
        if lead == "━" || lead == "╸" || lead == "─" {
            return Frame(key: name, display: "\(name)  downloading", bytes: nil, stage: .downloading,
                         isFinal: false, failed: false)
        }

        var hadGlyph = false
        if Self.zbSpinner.contains(lead) {
            tail = String(tail.dropFirst()).trimmingCharacters(in: .whitespaces)
            hadGlyph = true
        }
        let isCheck = tail.unicodeScalars.first == Self.zbCheck
        let isCross = tail.unicodeScalars.first == Self.zbCross
        let message = isCheck || isCross ? String(tail.dropFirst()).trimmingCharacters(in: .whitespaces) : tail
        let lower = message.lowercased()

        let stage: Stage
        var isFinal = false
        switch lower {
        case "downloading...": stage = .downloading
        case "unpacking...", "unpacked": stage = .unpacking
        case "linking...", "linked": stage = .linking
        case "running post-install...": stage = .postInstall
        case _ where lower.hasPrefix("keg-only ("): stage = .linking
        case "installed", "upgraded", "post-install done", "post-install failed":
            guard isCheck || isCross else { return nil }
            stage = .done
            isFinal = true
        default:
            return nil
        }
        guard hadGlyph || isCheck || isCross || stage != .downloading else { return nil }
        let glyph = isCheck ? "✓ " : isCross ? "✗ " : ""
        return Frame(key: name, display: "\(name)  \(glyph)\(message)", bytes: nil, stage: stage,
                     isFinal: isFinal, failed: isCross)
    }

    // MARK: - Byte counts

    nonisolated(unsafe) private static let bytePattern = #/([0-9]+(?:\.[0-9]+)?)\s*([KMGT]?i?B)\s*/\s*([0-9]+(?:\.[0-9]+)?)\s*([KMGT]?i?B)/#
    nonisolated(unsafe) private static let partialBytePattern = #/([0-9]+(?:\.[0-9]+)?)\s*([KMGT]?i?B)\s*/\s*-+/#

    /// Parses "45.2MB/140.0MB", "1.23 MiB/4.56 MiB" (total known) or "16.1MB/-------" (total unknown) into bytes.
    static func byteProgress(in text: String) -> (done: Double, total: Double?)? {
        if let match = text.firstMatch(of: bytePattern),
           let done = Double(match.output.1), let total = Double(match.output.3) {
            return (byteCount(done, unit: match.output.2), byteCount(total, unit: match.output.4))
        }
        if let match = text.firstMatch(of: partialBytePattern), let done = Double(match.output.1) {
            return (byteCount(done, unit: match.output.2), nil)
        }
        return nil
    }

    static func byteText(in text: String) -> String? {
        text.firstMatch(of: bytePattern).map { "\($0.output.1)\($0.output.2)/\($0.output.3)\($0.output.4)" }
    }

    /// Converts a size with a decimal (`KB`, `MB`) or binary (`KiB`, `MiB`) unit to bytes.
    static func byteCount(_ value: Double, unit: some StringProtocol) -> Double {
        let upper = unit.uppercased()
        let base: Double = upper.contains("I") ? 1024 : 1000
        let exponent: Double = switch upper.first {
        case "K": 1
        case "M": 2
        case "G": 3
        case "T": 4
        default: 0
        }
        return value * pow(base, exponent)
    }
}
