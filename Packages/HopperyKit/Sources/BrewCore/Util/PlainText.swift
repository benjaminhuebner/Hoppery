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
