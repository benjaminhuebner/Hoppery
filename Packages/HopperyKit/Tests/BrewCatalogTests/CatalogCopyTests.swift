//
//  CatalogCopyTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.10.26.
//

import BrewCore
import Foundation
import Testing

/// The curated texts in `Catalog/` never talk about prices or licenses. Reads the sources the seed is built from, so
/// a new entry with "It is free and open source" fails here before it reaches `SeedCatalog.json`.
@Suite("Catalog copy has no price or license words")
struct CatalogCopyTests {
    /// One text a person reads, and where it comes from.
    struct CopyText: Sendable {
        var file: String
        var field: String
        var text: String
    }

    /// `#filePath` is `<repo>/Packages/HopperyKit/Tests/BrewCatalogTests/CatalogCopyTests.swift`.
    static let catalogFolder: URL = {
        var url = URL(filePath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appending(path: "Catalog", directoryHint: .isDirectory)
    }()

    @Test func noCuratedTextMentionsOpenSourcePricesOrLicenses() throws {
        let texts = try Self.catalogTexts()
        #expect(texts.contains { $0.file.hasPrefix("entries/") }, "no entries found in \(Self.catalogFolder.path)")
        #expect(texts.contains { $0.file == "editorial.json" }, "no editorial texts found")
        for copy in texts {
            for phrase in Self.forbiddenPhrases(in: copy.text) {
                Issue.record("\(copy.file) \(copy.field): “\(phrase)” in “\(copy.text)”")
            }
        }
    }

    // MARK: The checker itself

    @Test(arguments: [
        ("It is free and open source.", ["free", "open source"]),
        ("An open-source editor", ["open-source"]),
        ("Opensource tools", ["Opensource"]),
        ("A paid Pro license adds more.", ["paid", "license"]),
        ("Pricing starts at one plan.", ["Pricing"]),
        ("Released under the GPL", ["GPL"]),
        ("MIT licensed", ["licensed"]),
        ("Under the MIT License", ["MIT License"]),
        ("Apache 2.0", ["Apache"]),
        ("Free video downloader", ["Free"]),
        ("Licence and price", ["Licence", "price"]),
        ("Built from the public Code - OSS project", ["OSS"]),
        ("A FOSS alternative", ["FOSS"]),
    ])
    func checkerFindsPriceAndLicenseWords(text: String, expected: [String]) {
        #expect(Set(Self.forbiddenPhrases(in: text)) == Set(expected))
    }

    @Test(arguments: [
        "A distraction-free writing app",
        "Free-form notes",
        "Free up space on your Mac",
        "It can free disk space and free memory.",
        "FreeCAD reads STEP files",
        "Freedom from trackers",
    ])
    func checkerAllowsOtherSensesOfFree(text: String) {
        #expect(Self.forbiddenPhrases(in: text).isEmpty)
    }

    // MARK: Helpers

    /// The words this suite refuses, as found in `text`.
    static func forbiddenPhrases(in text: String) -> [String] {
        let patterns = [
            #"(?i)\bopen[- ]?source\b"#,
            #"(?i)\b(price|priced|pricing|paid|licen[cs]e[ds]?|GPL|MIT license|Apache)\b"#,
            // "free" unless hyphenated ("distraction-free", "free-form") or followed by up, space, disk or memory.
            #"(?i)(?<!-)\bfree\b(?!-)(?!\s+(?:up|space|disk|memory)\b)"#,
            // Open source in other words ("Code - OSS"); capitals only, so "boss" and "gloss" pass.
            #"\b(?:F?OSS|FLOSS)\b"#,
        ]
        let range = NSRange(text.startIndex..., in: text)
        return patterns.flatMap { pattern -> [String] in
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                Issue.record("invalid pattern \(pattern)")
                return []
            }
            return regex.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
        }
    }

    /// Every text of `Catalog/entries/*.json` and `Catalog/editorial.json` that reaches a person.
    static func catalogTexts() throws -> [CopyText] {
        let entriesFolder = catalogFolder.appending(path: "entries", directoryHint: .isDirectory)
        let files = try FileManager.default.contentsOfDirectory(at: entriesFolder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var texts: [CopyText] = []
        for url in files {
            let entry = try JSONDecoder.brew.decode(EntryText.self, from: Data(contentsOf: url))
            let file = "entries/\(url.lastPathComponent)"
            let fields: [(String, String?)] = [
                ("name", entry.name), ("subtitle", entry.subtitle), ("description", entry.description),
                ("editorsNote", entry.editorsNote),
            ]
            for case let (field, text?) in fields { texts.append(CopyText(file: file, field: field, text: text)) }
            for (index, tag) in (entry.tags ?? []).enumerated() {
                texts.append(CopyText(file: file, field: "tags[\(index)]", text: tag))
            }
        }

        let editorial = try JSONDecoder.brew.decode(
            EditorialText.self, from: Data(contentsOf: catalogFolder.appending(path: "editorial.json")))
        for story in editorial.stories {
            let fields: [(String, String?)] = [("eyebrow", story.eyebrow), ("title", story.title), ("body", story.body)]
            for case let (field, text?) in fields {
                texts.append(CopyText(file: "editorial.json", field: "stories[\(story.id)].\(field)", text: text))
            }
        }
        for collection in editorial.collections {
            let fields: [(String, String?)] = [("title", collection.title), ("subtitle", collection.subtitle)]
            for case let (field, text?) in fields {
                texts.append(CopyText(file: "editorial.json", field: "collections[\(collection.id)].\(field)", text: text))
            }
        }
        return texts
    }

    /// The fields of a curated entry that a person reads (`CuratedEntry`; workflow `_` keys are never shown).
    private struct EntryText: Decodable {
        var name: String?
        var subtitle: String?
        var description: String?
        var editorsNote: String?
        var tags: [String]?
    }

    /// The texts of Discover's stories and collections (`FeaturedStory`, `EditorialCollection`).
    private struct EditorialText: Decodable {
        struct Story: Decodable {
            var id: String
            var eyebrow: String?
            var title: String?
            var body: String?
        }

        struct Collection: Decodable {
            var id: String
            var title: String?
            var subtitle: String?
        }

        var stories: [Story]
        var collections: [Collection]
    }
}
