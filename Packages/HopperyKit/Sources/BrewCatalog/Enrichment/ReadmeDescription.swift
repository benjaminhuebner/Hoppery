//
//  ReadmeDescription.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.09.26.
//

import BrewCore
import Foundation

/// A GitHub README as an app description: introduction and user-facing sections, without install, build, contributing
/// or license sections, badges, images, tables, code blocks and HTML; cut at a paragraph to `maxCharacters`.
enum ReadmeDescription {
    static let maxCharacters = 6000
    /// A shorter result says no more than the repository's one-line description.
    static let minLetters = 60

    /// - Parameters:
    ///   - readme: the README's Markdown.
    ///   - base: the README's raw URL; relative links resolve against the repository's page for it.
    ///   - names: the app's name and the repository's name: a first title that is one of them is left out.
    static func markdown(from readme: String, base: URL, names: [String]) -> String? {
        let definitions = referenceDefinitions(in: readme)
        let linkBase = githubPageBase(for: base)
        let text = htmlToMarkdown(stripCodeAndComments(readme))
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let simplifiedNames = Set(names.map(\.simplified).filter { !$0.isEmpty })

        var output: [String] = []
        var pendingTitles: [String] = []
        var skipLevel: Int?
        var sawContent = false
        var sawTitle = false
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let next = index + 1 < lines.count ? lines[index + 1] : nil
            index += 1

            // Headings: "# Title", or a line underlined with === / ---.
            var heading: (level: Int, title: String)?
            if let atx = atxHeading(line) {
                heading = atx
            } else if let next, !line.trimmingCharacters(in: .whitespaces).isEmpty, !isListItem(line),
                      let level = setextLevel(next) {
                heading = (level, line.trimmingCharacters(in: .whitespaces))
                index += 1
            }
            if let heading {
                let title = plainTitle(heading.title)
                if let level = skipLevel, heading.level > level { continue }
                skipLevel = nil
                if isDeniedSection(title) {
                    skipLevel = heading.level
                    continue
                }
                // The README's own title, usually the app's name: the page shows that already.
                if !sawTitle, !sawContent, simplifiedNames.contains(title.simplified) || title.simplified.isEmpty {
                    sawTitle = true
                    continue
                }
                sawTitle = true
                if !title.isEmpty { pendingTitles.append(title) }
                continue
            }
            if skipLevel != nil { continue }

            guard let cleaned = cleanLine(line, definitions: definitions, linkBase: linkBase) else { continue }
            if cleaned.isEmpty {
                if output.last?.isEmpty == false { output.append("") }
                continue
            }
            if !pendingTitles.isEmpty {
                if output.last?.isEmpty == false { output.append("") }
                // A section with only subsections shows the subsection's title.
                output.append("**\(pendingTitles.last!)**")
                pendingTitles.removeAll()
            }
            // A simple line under the title of the README is its tagline when it repeats the name: drop it.
            if !sawContent, simplifiedNames.contains(cleaned.simplified) { continue }
            sawContent = true
            output.append(cleaned)
            if output.reduce(0, { $0 + $1.count }) > maxCharacters { break }
        }
        while output.last?.isEmpty == true { output.removeLast() }
        while output.first?.isEmpty == true { output.removeFirst() }
        let result = truncated(output)
        let letters = result.unicodeScalars.filter(CharacterSet.letters.contains).count
        return letters >= minLetters ? result : nil
    }

    // MARK: Sections

    /// Section titles (lower-cased, emoji and punctuation removed) whose sections are for developers or about the
    /// project rather than the app.
    private static let deniedPrefixes = [
        "install", "how to install", "setup", "set up", "getting started", "quick start", "quickstart", "build",
        "compil", "development", "developing", "develop ", "for developers", "hacking", "contribut", "license",
        "licence", "licensing", "copyright", "credit", "acknowledg", "thanks", "thank you", "special thanks",
        "sponsor", "donat", "support the", "support this", "support us", "support me", "support my",
        "support development", "support the project", "backers", "funding", "buy me", "faq", "frequently asked",
        "changelog", "change log", "release notes", "roadmap", "todo", "to do", "translat", "locali", "i18n",
        "table of contents", "contents", "star history", "stargazers", "related", "similar", "alternative",
        "see also", "other projects", "author", "maintainer", "contact", "community", "troubleshoot", "known issues",
        "reporting", "report a bug", "bug report", "security", "code of conduct", "uninstall", "download",
        "homebrew", "packaging", "running from source", "run from source", "from source", "testing", "tests",
        "screenshot", "gallery", "demo", "preview", "disclaimer", "legal", "privacy policy", "api ", "docker",
        // The same sections in German READMEs.
        "einrichtung", "erste schritte", "schnellstart", "kompilier", "selbst bauen", "entwicklung", "für entwickler",
        "mitwirk", "beitrag", "lizenz", "urheberrecht", "danksagung", "dank an", "vielen dank", "spende", "sponsoren",
        "häufig gestellte fragen", "häufige fragen", "änderungsprotokoll", "versionshinweise", "versionsgeschichte",
        "übersetz", "lokalisier", "inhaltsverzeichnis", "verwandte projekte", "ähnliche projekte", "alternativen",
        "siehe auch", "andere projekte", "kontakt", "fehlerbehebung", "bekannte probleme", "fehler melden",
        "verhaltenskodex", "deinstall", "herunterladen", "aus dem quellcode", "bildschirmfoto", "vorschau",
        "haftungsausschluss", "rechtliches", "datenschutzerklärung", "unterstütze das projekt", "unterstütze uns",
        // And in French ones.
        "premiers pas", "démarrage rapide", "développement", "pour les développeurs", "contribu", "droits d",
        "crédits", "remerciements", "merci", "dons", "faire un don", "soutenir", "soutien", "parrain",
        "foire aux questions", "questions fréquentes", "journal des modifications", "notes de version",
        "historique des versions", "feuille de route", "à faire", "traduction", "localisation", "table des matières",
        "sommaire", "projets similaires", "projets liés", "voir aussi", "autres projets", "auteur", "communauté",
        "dépannage", "problèmes connus", "signaler", "sécurité", "code de conduite", "désinstall", "télécharg",
        "depuis les sources", "à partir des sources", "à partir du code source", "captures d", "capture décran",
        "aperçu", "avertissement", "mentions légales", "politique de confidentialité",
    ]
    private static let deniedTitles: Set<String> = [
        "support", "help", "stars", "history", "changes", "releases", "issues", "bugs", "api", "links", "toc",
        "credits", "license", "install", "usage with homebrew", "requirements for development", "chat", "discord",
        "unterstützung", "hilfe", "inhalt", "danke", "autor", "autoren", "mitwirkende", "tests", "bauen",
        "aide", "assistance", "licence", "contributeurs", "compilation",
    ]

    static func isDeniedSection(_ title: String) -> Bool {
        let key = title.lowercased()
            .unicodeScalars.filter { CharacterSet.letters.contains($0) || $0 == " " || CharacterSet.decimalDigits.contains($0) }
            .map(String.init).joined()
            .trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return false }
        if deniedTitles.contains(key) { return true }
        let spaced = key + " "
        return deniedPrefixes.contains { spaced.hasPrefix($0) }
    }

    private static func atxHeading(_ line: String) -> (level: Int, title: String)? {
        let trimmed = line.drop { $0 == " " }
        guard line.count - trimmed.count <= 3, trimmed.first == "#" else { return nil }
        let level = trimmed.prefix { $0 == "#" }.count
        guard level <= 6 else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        while title.hasSuffix("#") { title.removeLast() }
        return (level, title.trimmingCharacters(in: .whitespaces))
    }

    private static func setextLevel(_ line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        if trimmed.allSatisfy({ $0 == "=" }) { return 1 }
        if trimmed.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    private static func isListItem(_ line: String) -> Bool {
        line.range(of: #"^\s*([-*+]|\d+[.)])\s"#, options: .regularExpression) != nil
    }

    /// A title as plain text: links and emphasis reduced to their words, emoji short codes and pictographs removed.
    static func plainTitle(_ raw: String) -> String {
        var title = raw
        let rules: [(String, String)] = [
            (#"!\[[^\]]*\]\([^)]*\)"#, ""),
            (#"\[([^\]]*)\]\([^)]*\)"#, "$1"),
            (#"\[([^\]]*)\]\[[^\]]*\]"#, "$1"),
            (#"(\*\*|__|\*|_|`)"#, ""),
            (#"(?<![\w:]):[a-z0-9_+\-]*[a-z][a-z0-9_+\-]*:(?![\w:])"#, ""),
        ]
        for (pattern, template) in rules {
            title = title.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        title = String(title.unicodeScalars.filter { !isPictograph($0) }.map(Character.init))
        return title.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":-–—|·")))
    }

    private static func isPictograph(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        if properties.isEmojiPresentation { return true }
        // Variation selectors and the zero-width joiner of emoji sequences.
        return scalar.value == 0x200D || (0xFE00...0xFE0F).contains(scalar.value)
            || (properties.isEmoji && scalar.value > 0x2000 && !CharacterSet.alphanumerics.contains(scalar))
    }

    // MARK: Lines

    /// The line ready for the description, "" for a paragraph break, nil to leave it out.
    private static func cleanLine(_ raw: String, definitions: [String: String], linkBase: URL?) -> String? {
        var line = raw.replacingOccurrences(of: "\t", with: "    ")
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "" }
        // Tables, horizontal rules, link definitions and GitHub's alert markers.
        if trimmed.hasPrefix("|") || trimmed.range(of: #"^:?-{3,}:?(\s*\|\s*:?-{3,}:?)+$"#, options: .regularExpression) != nil {
            return nil
        }
        if trimmed.range(of: #"^([-*_]\s*){3,}$"#, options: .regularExpression) != nil { return "" }
        if trimmed.range(of: #"^\[[^\]^][^\]]*\]:\s*\S+"#, options: .regularExpression) != nil { return nil }
        if trimmed.range(of: #"^>\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return nil
        }
        // Blockquote markers.
        line = line.replacingOccurrences(of: #"^\s*(>\s?)+"#, with: "", options: .regularExpression)

        // List items keep one level of indentation per two spaces (at most two levels).
        var prefix = ""
        if let match = line.range(of: #"^\s*[-*+]\s+(\[[ xX]\]\s+)?"#, options: .regularExpression) {
            let indent = line[..<match.lowerBound].count + line[match].prefix { $0 == " " }.count
            prefix = String(repeating: "    ", count: min(indent / 2, 2)) + "• "
            line.removeSubrange(match)
        } else if let match = line.range(of: #"^\s*\d+[.)]\s+"#, options: .regularExpression) {
            let number = line[match].trimmingCharacters(in: .whitespaces)
            let indent = line[match].prefix { $0 == " " }.count
            prefix = String(repeating: "    ", count: min(indent / 2, 2)) + number.dropLast() + ". "
            line.removeSubrange(match)
        } else {
            line = line.trimmingCharacters(in: .whitespaces)
        }

        let (body, linkCount, lettersOutsideLinks) = inline(line, definitions: definitions, linkBase: linkBase)
        let content = body.trimmingCharacters(in: .whitespaces)
        if content.isEmpty { return prefix.isEmpty ? "" : nil }
        // A line of nothing but links (navigation, "Download"), or of links with a word or two between them
        // ("English | 简体中文 | 日本語"): not description. List items stay.
        if prefix.isEmpty, linkCount > 0, lettersOutsideLinks == 0 || (linkCount >= 2 && lettersOutsideLinks < 24) {
            return nil
        }
        return prefix + content
    }

    /// Inline Markdown made safe and quiet: images, emoji short codes and HTML gone, reference links resolved,
    /// relative links pointed at GitHub, other links reduced to their text. Returns the line, how many links it
    /// has and how many letters stand outside them.
    private static func inline(_ line: String, definitions: [String: String],
                               linkBase: URL?) -> (String, Int, Int) {
        var text = line
        let removals = [
            #"\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)"#,      // linked image (badge)
            #"\[!\[[^\]]*\]\[[^\]]*\]\]\([^)]*\)"#,
            #"\[!\[[^\]]*\]\([^)]*\)\]\[[^\]]*\]"#,
            #"!\[[^\]]*\]\([^)]*\)"#,                   // image
            #"!\[[^\]]*\]\[[^\]]*\]"#,
            #"(?<![\w:/]):[a-z0-9_+\-]*[a-z][a-z0-9_+\-]*:(?![\w:])"#, // :rocket:
        ]
        for pattern in removals {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"__(\S(?:.*?\S)?)__"#, with: "**$1**", options: .regularExpression)

        // Links: [text](destination "title"), [text][label], [text][], <https://…>.
        var result = ""
        var linkCount = 0
        var outside = ""
        var rest = Substring(text)
        let linkPattern = #/\[([^\[\]]+)\](?:\(\s*<?([^()\s>]*(?:\([^()\s]*\)[^()\s>]*)*)>?(?:\s+["'][^"']*["'])?\s*\)|\[([^\]]*)\])|<(https?://[^>\s]+)>/#
        while let match = rest.firstMatch(of: linkPattern) {
            let before = rest[..<match.range.lowerBound]
            result += before
            outside += before
            if let auto = match.output.4 {
                linkCount += 1
                if let url = URL(string: String(auto)), url.isSecureWebURL || url.isWebURL {
                    result += "[\(url.displayHostAndPath)](\(url.absoluteString))"
                }
            } else {
                let label = String(match.output.1 ?? "")
                var destination: String?
                if let inline = match.output.2 {
                    destination = String(inline)
                } else if let reference = match.output.3 {
                    let key = ReadmeImages.normalizedLabel(reference.isEmpty ? label : String(reference))
                    destination = definitions[key]
                } else {
                    destination = nil
                }
                if let destination, let url = resolve(destination, linkBase: linkBase) {
                    linkCount += 1
                    result += "[\(label)](\(url.absoluteString))"
                } else if match.output.3 != nil, destination == nil {
                    // "[x][y]" without a definition is just text in brackets.
                    result += String(rest[match.range])
                    outside += label
                } else {
                    linkCount += 1
                    result += label
                }
            }
            rest = rest[match.range.upperBound...]
        }
        result += rest
        outside += rest
        let letters = outside.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let collapsed = result.replacingOccurrences(of: #"[ ]{2,}"#, with: " ", options: .regularExpression)
        return (collapsed, linkCount, letters)
    }

    /// A web link for a link destination: absolute http(s) addresses as they are, paths in the repository on its
    /// GitHub page. Anchors, mail and other schemes give nil (the text stays, without a link).
    private static func resolve(_ destination: String, linkBase: URL?) -> URL? {
        let trimmed = HTMLHead.decodeEntities(destination.trimmingCharacters(in: .whitespaces))
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url.isWebURL && !url.isLocalHost ? url : nil
        }
        guard let linkBase else { return nil }
        let path = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        let base = trimmed.hasPrefix("/") ? repositoryRoot(of: linkBase) : linkBase
        guard let base, let url = URL(string: path, relativeTo: base)?.absoluteURL, url.isSecureWebURL else { return nil }
        return url
    }

    /// `https://github.com/<owner>/<repo>/blob/<ref>/<folder>/` for a raw README URL
    /// (`https://raw.githubusercontent.com/<owner>/<repo>/<ref>/<folder>/README.md`).
    private static func githubPageBase(for base: URL) -> URL? {
        guard base.host()?.lowercased() == "raw.githubusercontent.com" else { return nil }
        let parts = base.path(percentEncoded: true).split(separator: "/").map(String.init)
        guard parts.count >= 4 else { return nil }
        let folder = parts.dropFirst(3).dropLast().joined(separator: "/")
        let path = "https://github.com/\(parts[0])/\(parts[1])/blob/\(parts[2])/" + (folder.isEmpty ? "" : folder + "/")
        return URL(string: path)
    }

    private static func repositoryRoot(of pageBase: URL) -> URL? {
        let parts = pageBase.path(percentEncoded: true).split(separator: "/")
        guard parts.count >= 4 else { return nil }
        return URL(string: "https://github.com/" + parts.prefix(4).joined(separator: "/") + "/")
    }

    // MARK: Release notes

    /// A release's notes as Markdown the page can show: HTML turned into Markdown, images, videos and badges
    /// removed, links and emphasis kept (the page shows only web links as links).
    static func releaseMarkdown(_ body: String) -> String {
        var text = body.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: #"<!--[\s\S]*?(-->|$)"#, with: "", options: .regularExpression)
        text = htmlToMarkdown(text)
        let removals = [
            #"\[!\[[^\]]*\]\([^)]*\)\]\([^)]*\)"#,
            #"!\[[^\]]*\]\([^)]*\)"#,
            #"!\[[^\]]*\]\[[^\]]*\]"#,
            // A bare attachment address on its own line (a video or image GitHub shows inline).
            #"(?m)^\s*https://github\.com/user-attachments/assets/\S+\s*$"#,
        ]
        for pattern in removals {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Whole text

    /// Code blocks (fenced and indented after a blank line) and HTML comments removed.
    private static func stripCodeAndComments(_ markdown: String) -> String {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: #"<!--[\s\S]*?(-->|$)"#, with: "", options: .regularExpression)
        var lines: [Substring] = []
        var fence: (marker: Character, count: Int)?
        var previousBlank = true
        var inIndentedCode = false
        var lastNonBlank: Substring?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            let marker = trimmed.first
            let run = marker.map { m in trimmed.prefix { $0 == m }.count } ?? 0
            if let open = fence {
                if marker == open.marker, run >= open.count, trimmed.dropFirst(run).allSatisfy(\.isWhitespace) {
                    fence = nil
                    lines.append("")
                }
                continue
            }
            if let marker, marker == "`" || marker == "~", run >= 3 {
                fence = (marker, run)
                continue
            }
            let isBlank = trimmed.isEmpty
            let isIndented = line.hasPrefix("    ") || line.hasPrefix("\t")
            if isIndented, !isBlank {
                // After a blank line, an indented line is code unless a list goes on above it.
                let continuesList = lastNonBlank.map(isListContinuation) ?? false
                if inIndentedCode || (previousBlank && !continuesList) {
                    inIndentedCode = true
                    previousBlank = false
                    continue
                }
            }
            if !isBlank {
                inIndentedCode = false
                lastNonBlank = line
            }
            previousBlank = isBlank
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// The line before an indented one belongs to a list, so the indented line continues the item (not code).
    private static func isListContinuation(_ line: Substring) -> Bool {
        isListItem(String(line)) || line.hasPrefix("  ")
    }

    /// HTML the way GitHub shows it, as Markdown: titles become headings, paragraphs and breaks become line breaks,
    /// links and emphasis keep their meaning, images and everything else disappear. Inline code is left alone.
    private static func htmlToMarkdown(_ text: String) -> String {
        guard text.contains("<") else { return text }
        // Protect inline code, where angle brackets are text.
        var codes: [String] = []
        var protected = ""
        var rest = Substring(text)
        while let match = rest.firstMatch(of: #/`[^`\n]+`/#) {
            protected += rest[..<match.range.lowerBound]
            protected += "\u{1}\(codes.count)\u{2}"
            codes.append(String(rest[match.range]))
            rest = rest[match.range.upperBound...]
        }
        protected += rest
        // A link or title spread over several lines becomes one line, so it stays one link or one heading.
        protected = protected.replacing(#/(?is)<(a|h[1-6])\b[^>]*>.*?</\1\s*>/#) { match in
            match.output.0.replacingOccurrences(of: #"\s*\n\s*"#, with: " ", options: .regularExpression)
        }

        let rules: [(String, String)] = [
            (#"(?is)<(picture|video|svg|script|style)\b.*?</\1\s*>"#, ""),
            (#"(?is)<h([1-6])\b[^>]*>(.*?)</h\1\s*>"#, "\n\n\u{3}H$1\u{3} $2\n\n"),
            // The address quoted or not (`href=https://…` is valid HTML).
            (#"(?is)<a\b[^>]*?\bhref\s*=\s*(?:["']([^"']*)["']|([^\s"'>]+))[^>]*>(.*?)</a\s*>"#, "[$3]($1$2)"),
            (#"(?is)<(b|strong)\b[^>]*>(.*?)</\1\s*>"#, "**$2**"),
            (#"(?is)<(i|em)\b[^>]*>(.*?)</\1\s*>"#, "*$2*"),
            (#"(?is)<code\b[^>]*>(.*?)</code\s*>"#, "`$1`"),
            (#"(?i)<br\s*/?>"#, "\n"),
            (#"(?i)<li\b[^>]*>"#, "\n- "),
            (#"(?i)</?(p|div|center|details|summary|table|thead|tbody|tr|ul|ol|blockquote|section|article|header|footer|dl|dt|dd|hr)\b[^>]*>"#, "\n"),
            (#"(?i)</?(td|th)\b[^>]*>"#, " "),
            (#"</?[A-Za-z][A-Za-z0-9-]*(\s[^<>]*)?/?>"#, ""),
        ]
        var result = protected
        for (pattern, template) in rules {
            result = result.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        // Headings from <hN> become "#" lines (the marker keeps the level through the tag rules).
        for level in 1...6 {
            result = result.replacingOccurrences(of: "\u{3}H\(level)\u{3}", with: String(repeating: "#", count: level))
        }
        // Empty links left by images inside <a>.
        result = result.replacingOccurrences(of: #"\[\s*\]\([^)]*\)"#, with: "", options: .regularExpression)
        result = HTMLHead.decodeEntities(result)
        for (index, code) in codes.enumerated() {
            result = result.replacingOccurrences(of: "\u{1}\(index)\u{2}", with: code)
        }
        return result
    }

    /// `[label]: destination` definitions, keyed by the normalized label.
    private static func referenceDefinitions(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let match = line.firstMatch(of: #/^\s{0,3}\[([^\]]+)\]:\s*<?([^\s>]+)>?/#) else { continue }
            let key = ReadmeImages.normalizedLabel(match.output.1)
            if result[key] == nil { result[key] = String(match.output.2) }
        }
        return result
    }

    /// The lines joined, ending at the last paragraph that fits in `maxCharacters`.
    private static func truncated(_ lines: [String]) -> String {
        var collapsed: [String] = []
        for line in lines where !(line.isEmpty && (collapsed.last?.isEmpty ?? true)) {
            collapsed.append(line)
        }
        let text = collapsed.joined(separator: "\n")
        guard text.count > maxCharacters else { return text }
        let prefix = text.prefix(maxCharacters)
        if let paragraph = prefix.range(of: "\n\n", options: .backwards), prefix.distance(from: prefix.startIndex, to: paragraph.lowerBound) > maxCharacters / 2 {
            return String(prefix[..<paragraph.lowerBound])
        }
        if let line = prefix.lastIndex(of: "\n") { return String(prefix[..<line]) }
        return String(prefix)
    }
}

extension URL {
    /// "example.com/docs" for a link label.
    fileprivate var displayHostAndPath: String {
        let host = hostWithoutWWW ?? absoluteString
        let path = path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? host : "\(host)/\(path)"
    }
}
