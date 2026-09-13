//
//  HTMLHead.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.09.26.
//

import BrewCore
import Foundation

/// Minimal parser for the `<meta>` and `<link>` tags of an HTML document's head.
struct HTMLHead: Equatable {
    /// og:image / twitter:image values in document order (Open Graph first).
    var imageCandidates: [String] = []
    /// hrefs of `rel="icon"` / `rel="apple-touch-icon"` links.
    var iconLinks: [String] = []
    /// hrefs of the `rel="apple-touch-icon"` links alone: the icon a site declares for a home screen.
    var touchIcons: [String] = []

    static func parse(_ html: String) -> HTMLHead {
        var head = html
        if let end = html.range(of: "</head>", options: .caseInsensitive) { head = String(html[..<end.lowerBound]) }

        var openGraph: [String] = []
        var twitter: [String] = []
        var icons: [String] = []
        var touchIcons: [String] = []
        for tag in tags(in: head) {
            let attributes = attributesOf(tag.body)
            switch tag.name {
            case "meta":
                let key = (attributes["property"] ?? attributes["name"] ?? "").lowercased()
                guard let content = attributes["content"]?.nonBlank else { continue }
                switch key {
                case "og:image", "og:image:url", "og:image:secure_url": openGraph.append(decodeEntities(content))
                case "twitter:image", "twitter:image:src": twitter.append(decodeEntities(content))
                default: break
                }
            case "link":
                let rel = (attributes["rel"] ?? "").lowercased()
                if rel.contains("icon"), let href = attributes["href"]?.nonBlank {
                    icons.append(decodeEntities(href))
                    if rel.contains("apple-touch-icon") { touchIcons.append(decodeEntities(href)) }
                }
            default:
                break
            }
        }
        return HTMLHead(imageCandidates: openGraph + twitter, iconLinks: icons, touchIcons: touchIcons)
    }

    private struct Tag { var name: String; var body: Substring }

    private static func tags(in html: String) -> [Tag] {
        var result: [Tag] = []
        var index = html.startIndex
        while let open = html[index...].firstIndex(of: "<") {
            let afterOpen = html.index(after: open)
            guard afterOpen < html.endIndex, let close = html[afterOpen...].firstIndex(of: ">") else { break }
            let inner = html[afterOpen..<close]
            let name = inner.prefix { $0.isLetter }.lowercased()
            if name == "meta" || name == "link" {
                result.append(Tag(name: name, body: inner.dropFirst(name.count)))
            }
            index = html.index(after: close)
        }
        return result
    }

    /// Parses `key="value"`, `key='value'` and `key=value` pairs; keys are lower-cased.
    static func attributesOf(_ body: Substring) -> [String: String] {
        var attributes: [String: String] = [:]
        let chars = Array(body)
        var i = 0
        func skipSpaces() { while i < chars.count, chars[i].isWhitespace || chars[i] == "/" { i += 1 } }
        while i < chars.count {
            skipSpaces()
            let keyStart = i
            while i < chars.count, !chars[i].isWhitespace, chars[i] != "=", chars[i] != "/" { i += 1 }
            let key = String(chars[keyStart..<i]).lowercased()
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            guard i < chars.count, chars[i] == "=" else {
                if !key.isEmpty { attributes[key] = attributes[key] ?? "" }
                if keyStart == i { i += 1 }
                continue
            }
            i += 1
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var value = ""
            if i < chars.count, chars[i] == "\"" || chars[i] == "'" {
                let quote = chars[i]
                i += 1
                let start = i
                while i < chars.count, chars[i] != quote { i += 1 }
                value = String(chars[start..<min(i, chars.count)])
                i += 1
            } else {
                let start = i
                while i < chars.count, !chars[i].isWhitespace { i += 1 }
                value = String(chars[start..<i])
            }
            if !key.isEmpty, attributes[key] == nil { attributes[key] = value }
        }
        return attributes
    }

    static func decodeEntities(_ string: String) -> String {
        guard string.contains("&") else { return string }
        var result = string
        // `&amp;` last so "&amp;quot;" decodes to "&quot;", not to a quote.
        let entities: [(String, String)] = [("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
                                            ("&#x2F;", "/"), ("&#47;", "/"), ("&amp;", "&")]
        for (entity, replacement) in entities { result = result.replacingOccurrences(of: entity, with: replacement) }
        return result
    }
}
