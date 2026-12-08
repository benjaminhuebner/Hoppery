//
//  APICatalogTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.12.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

@Suite("Hoppery API files")
struct APICatalogTests {
    static let now = Date(timeIntervalSince1970: 1_796_000_000)

    static let discoverJSON = #"""
    {"updatedAt":"2026-12-07T19:00:00Z","edition":"2026-12-07",
     "featured":[
      {"app":"cask:purge","kind":"new","label":{"en":"NEW ON HOMEBREW","de":"NEU BEI HOMEBREW"},
       "title":{"en":"Clear out caches","de":"Caches entfernen"},"reason":{"en":"It moves files to the Trash."},
       "image":"https://example.com/purge.png","validUntil":"2099-01-01T00:00:00Z"},
      {"app":"cask:old","kind":"update","label":{"en":"BIG UPDATE"},"title":{"en":"Old"},"reason":{"en":"Old."},
       "validUntil":"2020-01-01T00:00:00Z"}],
     "collections":[
      {"id":"switch","title":{"en":"Switching to Mac","fr":"Passer au Mac"},"subtitle":{"en":"Alt-Tab and more"},
       "apps":["cask:alt-tab","cask:rectangle","cask:maccy"],"validUntil":"2099-01-01T00:00:00Z"},
      {"id":"ended","title":{"en":"Ended"},"apps":["cask:a","cask:b","cask:c"],"validUntil":"2020-01-01T00:00:00Z"},
      {"id":"basics","title":{"en":"Command Line Basics"},"apps":["formula:git","formula:gh","formula:jq"],
       "requiresFormulae":true}]}
    """#

    static let casksJSON = #"""
    {"updatedAt":"2026-12-07T19:00:00Z","casks":[
     {"token":"maccy","subtitle":{"en":"Clipboard history","de":"Verlauf der Zwischenablage","fr":"Historique"},
      "description":{"en":"Keeps what you copy."},"categories":["utilities","productivity"],"developer":"p0deje",
      "icon":"https://cdn.jsdelivr.net/gh/alielsokary/CaskFlow@icons/maccy.png","bundleIdentifier":"org.p0deje.Maccy"},
     {"token":"firefox","categories":["browsers"],"icon":"https://cdn.jsdelivr.net/gh/alielsokary/CaskFlow@icons/firefox.png",
      "bundleIdentifier":"org.mozilla.firefox"},
     {"token":"lumen","displayName":"Lumen","icon":"https://example.com/lumen.png"}]}
    """#

    static let formulaeJSON = #"""
    {"updatedAt":"2026-12-06T19:00:00Z","formulae":[{"name":"jq","subtitle":{"en":"JSON processor"},"categories":["shell"]}]}
    """#

    static func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
        try JSONDecoder.brew.decode(type, from: Data(json.utf8))
    }

    static func catalog() throws -> CuratedCatalog {
        try APICatalog.curated(casks: decode(APICasks.self, casksJSON), formulae: decode(APIFormulae.self, formulaeJSON),
                               discover: decode(APIDiscover.self, discoverJSON), now: now)
    }

    @Test func packagesBecomeEntriesAndBulkData() throws {
        let catalog = try Self.catalog()
        #expect(Set(catalog.apps.keys) == ["cask:maccy", "cask:lumen", "formula:jq"], "firefox has no text of its own")
        let maccy = try #require(catalog.apps["cask:maccy"])
        #expect(maccy.subtitle == "Clipboard history")
        #expect(maccy.description == "Keeps what you copy.")
        #expect(maccy.developer == "p0deje")
        #expect(maccy.iconURL == nil, "CaskFlow's icon goes by token list")
        #expect(maccy.localizations?["de"]?.subtitle == "Verlauf der Zwischenablage")
        #expect(maccy.localizations?["fr"]?.subtitle == "Historique")
        #expect(maccy.localizations?["de"]?.description == nil, "a missing translation stays English")
        #expect(catalog.apps["cask:lumen"]?.iconURL == URL(string: "https://example.com/lumen.png"))
        #expect(catalog.apps["cask:lumen"]?.name == "Lumen")
        #expect(catalog.iconTokens == ["maccy", "firefox"])
        #expect(catalog.categories["cask:firefox"] == [.browsers])
        #expect(catalog.categories["cask:maccy"] == [.utilities, .productivity])
        #expect(catalog.categories["formula:jq"] == [AppCategory(rawValue: "shell")])
        #expect(catalog.bundleIdentifiers["cask:firefox"] == "org.mozilla.firefox")
        #expect(catalog.generatedAt == ISO8601DateFormatter().date(from: "2026-12-07T19:00:00Z"))
    }

    @Test func discoverLeavesOutWhatEnded() throws {
        let catalog = try Self.catalog()
        #expect(catalog.stories.map(\.appIDs) == [[.cask("purge")]])
        let story = try #require(catalog.stories.first)
        #expect(story.id == "2026-12-07-0")
        #expect(story.eyebrow == "NEW ON HOMEBREW")
        #expect(story.title == "Clear out caches")
        #expect(story.body == "It moves files to the Trash.")
        #expect(story.imageURL == URL(string: "https://example.com/purge.png"))
        #expect(story.localizations?["de"]?.title == "Caches entfernen")
        #expect(story.localizations?["de"]?.body == nil)

        #expect(catalog.collections.map(\.id) == ["switch", "basics"])
        #expect(catalog.collections.first?.localizations?["fr"]?.title == "Passer au Mac")
        #expect(catalog.collections.last?.requiresFormulae == true)
    }

    @Test func translationsFollowTheShownLanguage() throws {
        let german = try Self.catalog().localized(to: Locale.Language(identifier: "de"))
        #expect(german.apps["cask:maccy"]?.subtitle == "Verlauf der Zwischenablage")
        #expect(german.apps["cask:maccy"]?.description == "Keeps what you copy.")
        #expect(german.stories.first?.eyebrow == "NEU BEI HOMEBREW")
        #expect(german.collections.first?.title == "Switching to Mac")
    }

    @Test func withoutFilesNothingIsKnown() {
        let catalog = APICatalog.curated(casks: nil, formulae: nil, discover: nil, now: Self.now)
        #expect(catalog.apps.isEmpty && catalog.stories.isEmpty && catalog.collections.isEmpty)
        #expect(catalog.iconTokens == nil, "no cask list: unknown, not empty")
    }

    @Test func bundledCopyDecodes() throws {
        let seed = APISeed.bundled
        #expect((seed.casks?.casks.count ?? 0) > 1000)
        #expect((seed.formulae?.formulae.count ?? 0) > 10)
        #expect(seed.discover != nil)
    }
}
