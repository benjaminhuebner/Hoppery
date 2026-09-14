//
//  ReadmeImages.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.09.26.
//

import BrewCore
import Foundation

/// Image references in a README: inline and reference-style Markdown images and HTML `<img src>`.
enum ReadmeImages {
    struct Candidate: Hashable, Sendable {
        var url: URL
        /// `width` / `height` attributes of an `<img>` tag, in points.
        var declaredWidth: Int?
        var declaredHeight: Int?
        /// What the page says about the image: alt text, and an `<img>`'s title, class and id.
        var hint: String = ""

        /// False when the size the README shows it at marks an icon or a portrait or very wide image, so the
        /// download can be skipped.
        var isWorthProbing: Bool {
            if let declaredWidth, declaredWidth < 200 { return false }
            if let declaredHeight, declaredHeight < 120 { return false }
            if let declaredWidth, let declaredHeight, declaredHeight > 0 {
                let aspect = Double(declaredWidth) / Double(declaredHeight)
                return aspect >= 1.05 && aspect <= 2.5
            }
            return true
        }
    }

    /// Images in document order, outside code blocks and HTML comments, resolved against `base` (the README's raw
    /// URL). GitHub file pages are rewritten to raw files, badges, logos, icons, banners, SVGs and dark-mode
    /// copies are dropped, and every URL appears once.
    static func candidates(in markdown: String, base: URL) -> [Candidate] {
        let text = stripCodeAndComments(markdown)
        let definitions = referenceDefinitions(in: text)
        var seen = Set<URL>()
        var result: [Candidate] = []
        for reference in references(in: text, definitions: definitions) {
            guard let url = resolve(reference.source, base: base), !ScreenshotHeuristics.isLikelyDecoration(url),
                  seen.insert(url).inserted else { continue }
            result.append(Candidate(url: url, declaredWidth: reference.width, declaredHeight: reference.height,
                                    hint: reference.hint))
        }
        return result
    }

    private static let iconWords = ["icon", "logo"]
    /// The widest a README shows an app icon at, in points.
    private static let iconMaximumWidth = 320

    // MARK: Resolving

    /// An absolute https URL for an image reference, or nil. Relative paths resolve against the README's location;
    /// paths starting with "/" against the repository root (as GitHub renders them).
    static func resolve(_ raw: String, base: URL) -> URL? {
        var reference = HTMLHead.decodeEntities(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if reference.hasPrefix("<"), reference.hasSuffix(">") { reference = String(reference.dropFirst().dropLast()) }
        guard !reference.isEmpty, !reference.hasPrefix("#"),
              !reference.lowercased().contains("#gh-dark-mode-only") else { return nil }
        if reference.hasPrefix("/"), !reference.hasPrefix("//"), let root = repositoryRoot(of: base) {
            reference = root + reference.dropFirst()
        }
        guard let resolved = URL(string: reference, relativeTo: base)?.absoluteURL
            ?? reference.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                .flatMap({ URL(string: $0, relativeTo: base)?.absoluteURL }) else { return nil }
        var url = rawGitHubFile(resolved) ?? resolved
        guard url.isSecureWebURL, !url.isLocalHost else { return nil }
        if var components = URLComponents(url: url, resolvingAgainstBaseURL: false), components.fragment != nil {
            components.fragment = nil
            url = components.url ?? url
        }
        return url
    }

    /// `https://raw.githubusercontent.com/<owner>/<repo>/<ref>/` for a raw README URL.
    private static func repositoryRoot(of base: URL) -> String? {
        guard base.host()?.lowercased() == "raw.githubusercontent.com" else { return nil }
        let parts = base.path(percentEncoded: true).split(separator: "/")
        guard parts.count >= 3 else { return nil }
        return "https://raw.githubusercontent.com/" + parts.prefix(3).joined(separator: "/") + "/"
    }

    /// `github.com/<owner>/<repo>/blob|raw/<ref>/<path>` (an HTML page or a redirect) → the raw file.
    private static func rawGitHubFile(_ url: URL) -> URL? {
        guard let host = url.host()?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
        let parts = url.path(percentEncoded: true).split(separator: "/")
        guard parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" else { return nil }
        let path = ([parts[0], parts[1]] + parts[3...]).joined(separator: "/")
        return URL(string: "https://raw.githubusercontent.com/" + path)
    }

    // MARK: Scanning

    private struct Reference {
        var source: String
        var width: Int?
        var height: Int?
        var hint: String = ""
    }

    /// Removes HTML comments and fenced code blocks (``` and ~~~), which often hold example markup.
    private static func stripCodeAndComments(_ markdown: String) -> String {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var withoutComments = ""
        var rest = Substring(normalized)
        while let open = rest.range(of: "<!--") {
            withoutComments += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "-->") else {
                rest = ""
                break
            }
            rest = rest[close.upperBound...]
        }
        withoutComments += rest

        var lines: [Substring] = []
        var fence: (marker: Character, count: Int)?
        for line in withoutComments.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            let marker = trimmed.first
            let run = marker.map { m in trimmed.prefix { $0 == m }.count } ?? 0
            if let open = fence {
                if marker == open.marker, run >= open.count, trimmed.dropFirst(run).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                continue
            }
            if let marker, marker == "`" || marker == "~", run >= 3 {
                fence = (marker, run)
                continue
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// `[label]: destination "title"` lines, keyed by normalized label.
    private static func referenceDefinitions(in text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.drop { $0 == " " }
            guard line.count - trimmed.count <= 3, trimmed.first == "[",
                  let close = trimmed.firstIndex(of: "]") else { continue }
            let afterClose = trimmed.index(after: close)
            guard afterClose < trimmed.endIndex, trimmed[afterClose] == ":" else { continue }
            let label = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
            guard !label.isEmpty, !label.hasPrefix("^") else { continue }
            let rest = trimmed[trimmed.index(after: afterClose)...].drop { $0.isWhitespace }
            let destination: Substring
            if rest.first == "<", let end = rest.firstIndex(of: ">") {
                destination = rest[rest.index(after: rest.startIndex)..<end]
            } else {
                destination = rest.prefix { !$0.isWhitespace }
            }
            guard !destination.isEmpty else { continue }
            let key = normalizedLabel(label)
            if result[key] == nil { result[key] = String(destination) }
        }
        return result
    }

    /// Image references in document order.
    private static func references(in text: String, definitions: [String: String]) -> [Reference] {
        let bytes = Array(text.utf8)
        var result: [Reference] = []
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == ASCII.bang, index + 1 < bytes.count, bytes[index + 1] == ASCII.openBracket {
                let (reference, end) = markdownImage(bytes, at: index, definitions: definitions)
                if let reference { result.append(reference) }
                index = max(end, index + 1)
                continue
            }
            if byte == ASCII.lessThan, let (reference, end) = htmlImage(bytes, at: index) {
                if let reference { result.append(reference) }
                index = max(end, index + 1)
                continue
            }
            index += 1
        }
        return result
    }

    private enum ASCII {
        static let bang = UInt8(ascii: "!")
        static let openBracket = UInt8(ascii: "[")
        static let closeBracket = UInt8(ascii: "]")
        static let openParen = UInt8(ascii: "(")
        static let closeParen = UInt8(ascii: ")")
        static let lessThan = UInt8(ascii: "<")
        static let greaterThan = UInt8(ascii: ">")
        static let backslash = UInt8(ascii: "\\")
        static let newline = UInt8(ascii: "\n")
        static let doubleQuote = UInt8(ascii: "\"")
        static let singleQuote = UInt8(ascii: "'")

        static func isSpace(_ byte: UInt8) -> Bool {
            byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || byte == newline
        }
    }

    /// Longest alt text and longest `(destination "title")` / `<img …>` tag looked at. Real ones are far shorter; the
    /// bounds keep hostile markup ("![![![…", "<img \"<img \"…") from making the scan quadratic in a 512 KB README.
    private static let maxAltBytes = 1024
    private static let maxTagBytes = 4096

    /// Parses an `<img …>` tag starting at `start` ("<"). Nil when the tag isn't an img.
    private static func htmlImage(_ bytes: [UInt8], at start: Int) -> (Reference?, Int)? {
        let name = Array("img".utf8)
        guard start + 4 < bytes.count else { return nil }
        for (offset, letter) in name.enumerated() where bytes[start + 1 + offset] | 0x20 != letter { return nil }
        let afterName = bytes[start + 4]
        guard ASCII.isSpace(afterName) || afterName == UInt8(ascii: "/") || afterName == ASCII.greaterThan else {
            return nil
        }
        var close = start + 4
        var quote: UInt8?
        let end = min(bytes.count, start + maxTagBytes)
        while close < end {
            let byte = bytes[close]
            if let open = quote {
                if byte == open { quote = nil }
            } else if byte == ASCII.doubleQuote || byte == ASCII.singleQuote {
                quote = byte
            } else if byte == ASCII.greaterThan {
                break
            }
            close += 1
        }
        guard close < end else { return (nil, start + 4) }
        let attributes = HTMLHead.attributesOf(Substring(String(decoding: bytes[(start + 4)..<close], as: UTF8.self)))
        guard let source = attributes["src"]?.nonBlank else { return (nil, close + 1) }
        let hint = ["alt", "title", "class", "id"].compactMap { attributes[$0] }.joined(separator: " ")
        return (Reference(source: source, width: pixels(attributes["width"]), height: pixels(attributes["height"]),
                          hint: hint),
                close + 1)
    }
}
