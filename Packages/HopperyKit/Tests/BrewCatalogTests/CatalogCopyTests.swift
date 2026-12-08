//
//  CatalogCopyTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.10.26.
//

import BrewCore
import Foundation
import Testing

/// The texts of the Hoppery API that ship with the app (`Resources/Seed*.json`) never talk about prices or licenses.
@Suite("Catalog copy has no price or license words")
struct CatalogCopyTests {
    /// One text a person reads, and where it comes from.
    struct CopyText: Sendable {
        var file: String
        var field: String
        var text: String
    }

    /// `#filePath` is `<package>/Tests/BrewCatalogTests/CatalogCopyTests.swift`.
    static let resources: URL = {
        var url = URL(filePath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appending(path: "Sources/BrewCatalog/Resources", directoryHint: .isDirectory)
    }()

    @Test func noCuratedTextMentionsOpenSourcePricesOrLicenses() throws {
        let texts = try Self.catalogTexts()
        #expect(texts.contains { $0.file == "SeedCasks.json" }, "no cask texts found in \(Self.resources.path)")
        #expect(texts.contains { $0.file == "SeedDiscover.json" }, "no Discover texts found")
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

    /// Every English text of the bundled API files that reaches a person.
    static func catalogTexts() throws -> [CopyText] {
        func load<Value: Decodable>(_ type: Value.Type, _ file: String) throws -> Value {
            try JSONDecoder.brew.decode(type, from: Data(contentsOf: resources.appending(path: file)))
        }
        var texts: [CopyText] = []
        func add(_ file: String, _ field: String, _ text: String?) {
            if let text { texts.append(CopyText(file: file, field: field, text: text)) }
        }
        let packages = try [("SeedCasks.json", load(Packages.self, "SeedCasks.json").casks ?? []),
                            ("SeedFormulae.json", load(Packages.self, "SeedFormulae.json").formulae ?? [])]
        for (file, list) in packages {
            for package in list {
                let id = package.token ?? package.name ?? "?"
                add(file, "\(id).displayName", package.displayName)
                add(file, "\(id).subtitle", package.subtitle?["en"])
                add(file, "\(id).description", package.description?["en"])
                add(file, "\(id).editorsNote", package.editorsNote?["en"])
                for (index, tag) in (package.tags ?? []).enumerated() { add(file, "\(id).tags[\(index)]", tag) }
            }
        }
        let discover = try load(Discover.self, "SeedDiscover.json")
        for item in discover.featured {
            for (field, text) in [("label", item.label), ("title", item.title), ("reason", item.reason)] {
                add("SeedDiscover.json", "featured[\(item.app)].\(field)", text["en"])
            }
        }
        for collection in discover.collections {
            add("SeedDiscover.json", "collections[\(collection.id)].title", collection.title["en"])
            add("SeedDiscover.json", "collections[\(collection.id)].subtitle", collection.subtitle?["en"])
        }
        return texts
    }

    /// The fields of `casks.json` and `formulae.json` that a person reads.
    private struct Packages: Decodable {
        struct Package: Decodable {
            var token: String?
            var name: String?
            var displayName: String?
            var subtitle: [String: String]?
            var description: [String: String]?
            var editorsNote: [String: String]?
            var tags: [String]?
        }

        var casks: [Package]?
        var formulae: [Package]?
    }

    /// The texts of `discover.json`.
    private struct Discover: Decodable {
        struct Featured: Decodable {
            var app: String
            var label: [String: String]
            var title: [String: String]
            var reason: [String: String]
        }

        struct Collection: Decodable {
            var id: String
            var title: [String: String]
            var subtitle: [String: String]?
        }

        var featured: [Featured]
        var collections: [Collection]
    }
}
