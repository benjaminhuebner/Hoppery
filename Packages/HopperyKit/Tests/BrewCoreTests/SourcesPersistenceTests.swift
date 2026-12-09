//
//  SourcesPersistenceTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite struct SourcesPersistenceTests {
    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "hoppery-sources-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func orderAndSwitchesSurvive() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let persistence = SourcesPersistence(directory: dir)
        var zerobrewOn = PackageSource.zerobrew
        zerobrewOn.isEnabled = true
        persistence.saveSources([.homebrew, zerobrewOn])
        let sources = try #require(persistence.loadSources())
        #expect(sources.map(\.id) == [.homebrew, .zerobrew])
        #expect(sources.map(\.isEnabled) == [true, true])

        persistence.saveSources([.zerobrew, .homebrew])
        #expect(try #require(persistence.loadSources()).map(\.isEnabled) == [false, true])
    }

    @Test func unknownAndUnreadableEntriesAreLeftOut() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"[{"id":"other","isEnabled":true},{"id":"zerobrew"},{"id":"zerobrew","isEnabled":true},{"id":"homebrew","isEnabled":true}]"#.utf8)
            .write(to: dir.appending(path: "sources.json"))
        let sources = try #require(SourcesPersistence(directory: dir).loadSources())
        #expect(sources.map(\.id) == [.zerobrew, .homebrew])
        #expect(sources.map(\.isEnabled) == [true, true])
    }

    /// Homebrew can't be turned off, so nothing could turn it back on: a file that says otherwise doesn't count.
    @Test func homebrewAlwaysLoadsTurnedOn() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"[{"id":"zerobrew","isEnabled":false},{"id":"homebrew","isEnabled":false}]"#.utf8)
            .write(to: dir.appending(path: "sources.json"))
        let sources = try #require(SourcesPersistence(directory: dir).loadSources())
        #expect(sources.map(\.id) == [.zerobrew, .homebrew])
        #expect(sources.map(\.isEnabled) == [false, true])
    }

    @Test func aMissingBuiltInIsAddedAtTheEnd() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"[{"id":"homebrew","kind":"homebrew","name":"Homebrew","isEnabled":true}]"#.utf8)
            .write(to: dir.appending(path: "sources.json"))
        #expect(SourcesPersistence(directory: dir).loadSources()?.map(\.id) == [.homebrew, .zerobrew])
    }

    @Test func unreadableFileMeansDefaults() throws {
        let dir = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("{ not a list".utf8).write(to: dir.appending(path: "sources.json"))
        #expect(SourcesPersistence(directory: dir).loadSources() == nil)
    }
}
