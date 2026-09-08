//
//  ProductText.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import Foundation

// MARK: - Inline Markdown

/// Inline Markdown (bold, code, links) as styled text, whitespace kept. Only web links stay clickable: the text comes
/// from GitHub, which Hoppery doesn't control.
nonisolated private func inlineMarkdown(_ markdown: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace,
        failurePolicy: .returnPartiallyParsedIfPossible
    )
    var result = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    let unsafeLinks = result.runs.compactMap { run -> Range<AttributedString.Index>? in
        guard let link = run.link, !link.isWebURL else { return nil }
        return run.range
    }
    for range in unsafeLinks {
        result[range].link = nil
    }
    return result
}

// MARK: - Release notes

extension ReleaseNotes {
    nonisolated static func attributed(_ raw: String) -> AttributedString {
        inlineMarkdown(markdown(raw))
    }
}

// MARK: - README description

/// A description from a GitHub README (`AppEnrichment.readmeDescription`, already reduced to paragraphs, bold
/// section titles, bullets and inline links) as styled text. A bold heading that only repeats the section's own title
/// ("**About**", "**Overview**" under "About") is left out.
nonisolated enum ReadmeText {
    /// Headings that say what the page's "About" title says already (compared without case and a trailing colon).
    private static let sectionTitles: Set<String> = ["about", "description", "overview", "intro", "introduction"]

    static func attributed(_ markdown: String) -> AttributedString {
        inlineMarkdown(withoutTitleHeadings(markdown))
    }

    /// The README without lines that are only a bold heading repeating the section title, and without the doubled or
    /// leading empty lines that leaves.
    static func withoutTitleHeadings(_ markdown: String) -> String {
        var lines: [Substring] = []
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            if isTitleHeading(line) { continue }
            let isEmpty = line.allSatisfy(\.isWhitespace)
            if isEmpty, lines.last.map({ $0.allSatisfy(\.isWhitespace) }) ?? true { continue }
            lines.append(line)
        }
        while lines.last?.allSatisfy(\.isWhitespace) == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private static func isTitleHeading(_ line: Substring) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.count > 4, text.hasPrefix("**"), text.hasSuffix("**") else { return false }
        var title = text.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)
        if title.hasSuffix(":") { title.removeLast() }
        return sectionTitles.contains(title.lowercased())
    }
}

// MARK: - Requirements

/// The macOS version an app requires, from Homebrew values such as `"13"`, `"10.15"`, `">= :ventura"`.
nonisolated enum MacOSRequirement {
    private static let releaseNames: [String: String] = [
        "el_capitan": "10.11", "sierra": "10.12", "high_sierra": "10.13", "mojave": "10.14", "catalina": "10.15",
        "big_sur": "11", "monterey": "12", "ventura": "13", "sonoma": "14", "sequoia": "15", "tahoe": "26",
    ]

    /// "13", "10.15"; nil when it can't be told.
    static func version(for raw: String?) -> String? {
        guard let raw else { return nil }
        var version = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":>=< ").union(.whitespaces))
        if let mapped = releaseNames[version] { version = mapped }
        guard let first = version.first, first.isNumber,
              version.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        if version.hasSuffix(".0"), version.filter({ $0 == "." }).count == 1 { version.removeLast(2) }
        return version
    }

    /// True when `version` ("27", "26.2") is newer than the macOS this Mac runs.
    static func isUnmet(_ version: String, running: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion)
        -> Bool {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        let required = (parts.first ?? 0, parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0)
        return required > (running.majorVersion, running.minorVersion, running.patchVersion)
    }

    /// The macOS version the app needs when this Mac's is older ("27"); nil when it runs here or can't be told.
    static func unmetVersion(for raw: String?) -> String? {
        guard let version = version(for: raw), isUnmet(version) else { return nil }
        return version
    }
}

// MARK: - Links

extension URL {
    /// `hostWithoutWWW` for link labels, or the whole address when there is no host.
    var displayHost: String {
        hostWithoutWWW.flatMap(\.nonBlank) ?? absoluteString
    }
}
