//
//  CatalogCopyTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.10.26.
//

@testable import BrewCatalog
import Foundation
import Testing

/// The texts of the Hoppery API that ship with the app (`Resources/Seed*.json`) never talk about prices or licenses,
/// in any language.
@Suite("Catalog copy has no price or license words")
struct CatalogCopyTests {
    /// One text a person reads, and where it comes from.
    struct CopyText: Sendable {
        var file: String
        var field: String
        var text: String
    }

    @Test func noCuratedTextMentionsOpenSourcePricesOrLicenses() throws {
        let texts = try Self.catalogTexts(APISeed.bundled)
        #expect(texts.contains { $0.file == "SeedCasks.json" }, "no cask texts in the bundled copy")
        #expect(texts.contains { $0.file == "SeedDiscover.json" }, "no Discover texts in the bundled copy")
        for language in ["en", "de", "fr"] {
            #expect(texts.contains { $0.field.hasSuffix(".\(language)") }, "no texts in \(language)")
        }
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
        ("Kostenlos und ohne Werbung", ["Kostenlos"]),
        ("Die kostenlose Version reicht", ["kostenlose"]),
        ("Eine Lizenz für jeden Mac", ["Lizenz"]),
        ("Preise ab einem Euro", ["Preise"]),
        ("Un éditeur gratuit", ["gratuit"]),
        ("Gratuite pour toujours", ["Gratuite"]),
        ("Un prix unique", ["prix"]),
        ("Sous licence MIT", ["licence"]),
        ("Un logiciel open source", ["open source"]),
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
        "Fenster mit der Tastatur anordnen",
        "Organisez vos fenêtres au clavier",
    ])
    func checkerAllowsOtherSensesOfFree(text: String) {
        #expect(Self.forbiddenPhrases(in: text).isEmpty)
    }

    // MARK: Helpers

    /// The words this suite refuses, as found in `text`. The German and French words are those of the API's own check.
    static func forbiddenPhrases(in text: String) -> [String] {
        let patterns = [
            #"(?i)\bopen[- ]?source\b"#,
            #"(?i)\b(price|priced|pricing|paid|licen[cs]e[ds]?|licence\w*|GPL|MIT license|Apache"#
                + #"|gratuit\w*|kostenlos\w*|Lizenz\w*|Preis\w*|prix)\b"#,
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

    /// Every text of the bundled API files that reaches a person, in every language, read through the types the app
    /// decodes them with.
    static func catalogTexts(_ seed: APISeed) throws -> [CopyText] {
        let casks = try #require(seed.casks, "SeedCasks.json doesn't decode")
        let formulae = try #require(seed.formulae, "SeedFormulae.json doesn't decode")
        let discover = try #require(seed.discover, "SeedDiscover.json doesn't decode")
        var texts: [CopyText] = []
        func add(_ file: String, _ field: String, _ text: String?) {
            if let text { texts.append(CopyText(file: file, field: field, text: text)) }
        }
        func addLanguages(_ file: String, _ field: String, _ text: APIText?) {
            for (language, value) in text ?? [:] { add(file, "\(field).\(language)", value) }
        }
        for (file, list) in [("SeedCasks.json", casks.casks), ("SeedFormulae.json", formulae.formulae)] {
            for package in list {
                let id = package.token ?? package.name ?? "?"
                add(file, "\(id).displayName", package.displayName)
                addLanguages(file, "\(id).subtitle", package.subtitle)
                addLanguages(file, "\(id).description", package.description)
                addLanguages(file, "\(id).editorsNote", package.editorsNote)
                for (index, tag) in (package.tags ?? []).enumerated() { add(file, "\(id).tags[\(index)]", tag) }
            }
        }
        for item in discover.featured {
            for (field, text) in [("label", item.label), ("title", item.title), ("reason", item.reason)] {
                addLanguages("SeedDiscover.json", "featured[\(item.app.rawValue)].\(field)", text)
            }
        }
        for collection in discover.collections {
            addLanguages("SeedDiscover.json", "collections[\(collection.id)].title", collection.title)
            addLanguages("SeedDiscover.json", "collections[\(collection.id)].subtitle", collection.subtitle)
        }
        return texts
    }
}
