//
//  CategoryTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

@Suite("Categories")
struct CategoryTests {
    @Test func decodesCaskFlowCategoriesDocument() throws {
        let json = #"""
        {"version":2,"totalCasks":3,
         "categories":{"developerTools":{"displayName":"Developer Tools","icon":"hammer"}},
         "tokenToCategory":{"rectangle":{"primary":"utilities","secondary":["menuBar"]},
                            "5ire":{"primary":"developerTools","secondary":["ai","developerTools"]},
                            "odd":{"primary":"unknownKey","secondary":[]}},
         "appIdentities":{"obsidian":[{"bundleName":"Obsidian.app","bundleIdentifier":"md.obsidian"}]},
         "iconTokens":["rectangle","obsidian"],"cliTokens":["aptible"]}
        """#
        let data = try CaskFlow.decodeCategories(Data(json.utf8))
        #expect(data.categories["rectangle"] == [.utilities, .menuBar])
        #expect(data.categories["5ire"] == [.developerTools, .ai])
        #expect(data.categories["odd"] == nil)
        #expect(data.bundleIdentifier(for: "obsidian", appArtifacts: ["Obsidian.app"]) == "md.obsidian")
        #expect(data.iconTokens == ["rectangle", "obsidian"])
    }

    @Test func decodesAddedDates() throws {
        let json = #"{"version":1,"tokenAddedDates":{"0-ad":"2018-05-22T07:54:29Z","bad":"yesterday"}}"#
        let dates = try CaskFlow.decodeAddedDates(Data(json.utf8))
        #expect(dates.count == 1)
        #expect(dates["0-ad"] == Date(timeIntervalSince1970: 1_526_975_669))
    }

    @Test func appKeywordHeuristic() {
        #expect(CategoryMapper.guessAppCategories("Web browser").first == .browsers)
        #expect(CategoryMapper.guessAppCategories("Team chat and messaging").first == .communication)
        #expect(CategoryMapper.guessAppCategories("Native client for local LLMs").first == .ai)
        #expect(CategoryMapper.guessAppCategories("AI-powered writing assistant").contains(.ai), "hyphens split words")
        #expect(!CategoryMapper.guessAppCategories("Air quality monitor").contains(.ai), "'ai ' must be a whole word")
        #expect(CategoryMapper.guessAppCategories("Password manager that keeps you safe").first == .security)
        #expect(CategoryMapper.guessAppCategories("").isEmpty)
        #expect(CategoryMapper.guessAppCategories("Zzz qqq").isEmpty)
    }

    @Test func toolKeywordHeuristicStaysInToolCategories() {
        #expect(CategoryMapper.guessToolCategories("Lightweight and flexible command-line JSON processor").contains(.shell))
        #expect(CategoryMapper.guessToolCategories("Object-relational database system").first == .databases)
        #expect(CategoryMapper.guessToolCategories("Interpreted, interactive, object-oriented programming language").first == .languages)
        #expect(CategoryMapper.guessToolCategories("Internet file retriever via HTTP and FTP").first == .networking)
        #expect(CategoryMapper.guessToolCategories("Play, record, convert, and stream audio and video").first == .media)
        #expect(CategoryMapper.guessToolCategories("Cross-platform make").first == .developerTools)
        #expect(CategoryMapper.guessToolCategories("Upgrade all the things") == [.utilities], "fallback")
        let allowed = Set(AppCategory.toolCategories)
        for text in ["GNU Privacy Guard (OpenPGP)", "SMART hard drive monitoring", "Vi workalike", "x"] {
            #expect(CategoryMapper.guessToolCategories(text).allSatisfy(allowed.contains))
        }
    }

    @Test func keywordWordsSplitting() {
        #expect(KeywordMatcher.words("Hello, World! e-mail 2FA café") == ["hello", "world", "e", "mail", "2fa", "café"])
    }
}
