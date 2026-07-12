//
//  PlainText.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.07.26.
//

import Foundation

/// Turns release notes (GitHub Markdown, simple HTML) into calm plain text for the UI.
public enum PlainText {
    /// Removes HTML comments and tags, Markdown images, link syntax, emphasis markers and heading hashes,
    /// converts list markers to "•", and collapses blank lines. Keeps paragraph breaks.
    public static func releaseNotes(_ input: String) -> String {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n")
        let rules: [(String, String)] = [
            (#"<!--[\s\S]*?-->"#, ""),                       // HTML comments
            (#"!\[[^\]]*\]\([^)]*\)"#, ""),                  // Markdown images
            (#"<br\s*/?>"#, "\n"),
            (#"</?(p|div|li|ul|ol|h[1-6])[^>]*>"#, "\n"),
            (#"<[^>]+>"#, ""),                               // other tags
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),               // [text](url) → text
            (#"(?m)^\s{0,3}#{1,6}\s*"#, ""),                 // heading hashes
            (#"(?m)^\s*[-*+]\s+(\[[ xX]\]\s+)?"#, "• "),     // list markers / task boxes
            (#"(\*\*|__)(.+?)\1"#, "$2"),                    // bold
            (#"(?<![\w*])\*(?!\s)([^*\n]+?)\*(?![\w*])"#, "$1"), // italic
            (#"`{1,3}"#, ""),                                // code ticks
            (#"(?m)^\s*(-{3,}|\*{3,}|_{3,})\s*$"#, ""),      // horizontal rules
            (#"[ \t]+\n"#, "\n"),
            (#"\n{3,}"#, "\n\n"),
        ]
        for (pattern, template) in rules {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&nbsp;": " "]
        for (entity, value) in entities { text = text.replacingOccurrences(of: entity, with: value) }
        return GitHubLinks.shortened(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Release notes for display: plain text with an excerpt for update rows, calm Markdown for the version history.
public enum ReleaseNotes {
    public struct Cleaned: Equatable, Sendable {
        /// The whole text with paragraph breaks and "•" bullets.
        public let full: String
        /// The lines worth reading first ("What's Changed", "Full Changelog: …" and similar dropped).
        public let excerpt: String
    }

    /// Plain-text notes; nil when nothing but boilerplate is left.
    public static func cleaned(_ raw: String?) -> Cleaned? {
        guard let raw, !raw.isEmpty else { return nil }
        let full = PlainText.releaseNotes(raw)
        let excerpt = full.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !isBoilerplate($0) }
            .joined(separator: "\n")
        return excerpt.isEmpty ? nil : Cleaned(full: full, excerpt: excerpt)
    }

    /// The address when the notes are nothing but one web link ("https://obsidian.md/changelog/…"): bare, in angle
    /// brackets or as a Markdown link. Nil for notes with text.
    public static func onlyLink(_ notes: String) -> URL? {
        var text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<"), text.hasSuffix(">") {
            text = String(text.dropFirst().dropLast())
        } else if text.hasPrefix("["), text.hasSuffix(")"), let middle = text.range(of: "](") {
            text = String(text[middle.upperBound...].dropLast())
        }
        guard !text.isEmpty, !text.contains(where: \.isWhitespace),
              let url = URL(string: text), url.isWebURL else { return nil }
        return url
    }

    /// GitHub Markdown as calm Markdown: headings become plain lines, list markers bullets, HTML comments and rules
    /// disappear; inline Markdown stays.
    public static func markdown(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        while let start = text.range(of: "<!--") {
            guard let end = text.range(of: "-->", range: start.upperBound..<text.endIndex) else {
                text.removeSubrange(start.lowerBound..<text.endIndex)
                break
            }
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        var lines: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.count >= 3, Set(line).isSubset(of: ["-", "*", "_", " "]) { continue }
            if line.hasPrefix("#") {
                line = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            }
            for marker in ["* ", "- ", "+ "] where line.hasPrefix(marker) {
                line = "• " + line.dropFirst(marker.count)
                break
            }
            // Task list boxes ("- [x] Done") say nothing in notes of a published release.
            if line.hasPrefix("• [") {
                line = line.replacingOccurrences(of: #"^• \[[ xX]\]\s*"#, with: "• ", options: .regularExpression)
            }
            // Issue and pull request numbers ("(#1448)") are the developer's bookkeeping, not news for the user.
            line = line.replacingOccurrences(of: #"\s*\((?:#\d+(?:,\s*)?)+\)"#, with: "", options: .regularExpression)
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return GitHubLinks.linked(lines.joined(separator: "\n"))
    }

    private static let headings: Set<String> = [
        "what's changed", "what’s changed", "what's new", "what’s new", "changes", "changelog", "release notes",
        "new features", "features", "bug fixes", "fixes", "fixed", "improvements", "changed", "added", "removed",
        "highlights", "notes", "new", "other",
    ]

    /// Lines that say nothing about what changed: headings, signatures, checksums, pointers elsewhere.
    private static let junkPrefixes = [
        "full changelog", "new contributors", "pgp sig", "pgp signature", "signed-off-by", "sha256", "sha-256",
        "checksum", "see also", "see the full", "download", "installation", "install via",
    ]

    private static func isBoilerplate(_ line: String) -> Bool {
        let lower = line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":•· "))
        return headings.contains(lower) || junkPrefixes.contains { lower.hasPrefix($0) }
    }
}

/// Shortens bare GitHub addresses of pull requests, issues, commits and comparisons the way GitHub shows them
/// ("#1898", "a1b2c3d", "v2.0.3…v2.0.4"); generated release notes end every line with one. An address inside a
/// Markdown link (`[text](address)`, `<address>`) stays.
public enum GitHubLinks {
    private static let rules: [(pattern: String, label: String)] = {
        let repository = #"https://github\.com/[\w.-]+/[\w.-]+"#
        let bare = #"(?<!\]\()(?<!<)"#
        return [
            (bare + repository + #"/(?:pull|issues)/(\d+)(?:#[\w-]+)?"#, "#$1"),
            (bare + repository + #"/commit/([0-9a-f]{7})[0-9a-f]*"#, "$1"),
            (bare + repository + #"/compare/([\w.\-]+?)\.\.\.([\w.\-]+)"#, "$1…$2"),
        ]
    }()

    /// Plain text: the address becomes its short label ("in #1898").
    public static func shortened(_ text: String) -> String {
        replace(text) { label in label }
    }

    /// Markdown: the address becomes a link with its short label ("in [#1898](https://…)").
    public static func linked(_ markdown: String) -> String {
        replace(markdown) { label in "[\(label)]($0)" }
    }

    private static func replace(_ text: String, template: (String) -> String) -> String {
        guard text.contains("https://github.com/") else { return text }
        var result = text
        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template(rule.label))
        }
        return result
    }
}
