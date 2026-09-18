//
//  HomebrewFilesystemTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("Homebrew filesystem fallback")
struct HomebrewFilesystemTests {
    /// A fake prefix shaped like /opt/homebrew.
    private func makePrefix() throws -> TemporaryDirectory {
        let fm = FileManager.default
        let directory = try TemporaryDirectory()
        let prefix = directory.url
        func write(_ path: String, _ json: String) throws {
            let url = prefix.appending(path: path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(json.utf8).write(to: url)
        }
        // Formula from a tap brew refuses to load (real receipt fields, trimmed).
        try write("Cellar/multica/0.2.27/INSTALL_RECEIPT.json",
                  #"{"installed_on_request": true, "time": 1780000000, "source": {"tap": "multica-ai/tap", "spec": "stable"}}"#)
        // Renamed formula: the rack keeps its old name, brew reports it as sdl2-compat (alias "sdl2").
        try write("Cellar/sdl2/2.32.10/INSTALL_RECEIPT.json",
                  #"{"installed_on_request": false, "time": 1770000000, "source": {"tap": "homebrew/core"}}"#)
        // Core dependency with two kegs.
        try fm.createDirectory(at: prefix.appending(path: "Cellar/jq/1.7.1"), withIntermediateDirectories: true)
        try write("Cellar/jq/1.8.1/INSTALL_RECEIPT.json",
                  #"{"installed_on_request": false, "time": 1775000000, "source": {"tap": "homebrew/core"}}"#)
        // Cask with a receipt naming its app, plus the old token as a symlink (as brew leaves it after a rename).
        try fm.createDirectory(at: prefix.appending(path: "Caskroom/comfy/1.1.9,2611063zxyb71c9"), withIntermediateDirectories: true)
        try write("Caskroom/comfy/.metadata/INSTALL_RECEIPT.json",
                  #"{"time": 1759465611, "source": {"tap": "homebrew/cask", "version": "1.1.9,2611063zxyb71c9"}, "uninstall_artifacts": [{"app": ["Comfy Desktop.app"]}, {"zap": [{"trash": ["~/Library/Application Support/ComfyUI"]}]}]}"#)
        try fm.createSymbolicLink(atPath: prefix.appending(path: "Caskroom/comfyui").path, withDestinationPath: "comfy")
        return directory
    }

    @Test("Finds formulae and casks brew left out, skipping aliases and symlinked old tokens")
    func scan() throws {
        let prefix = try makePrefix()
        // No real app is read: an installed "Comfy Desktop.app" must not change the result.
        let filesystem = HomebrewFilesystem(prefix: prefix.url, home: URL(fileURLWithPath: "/Users/tester"),
                                            readApp: { _ in nil })

        let formulae = filesystem.formulae(excluding: ["sdl2-compat", "sdl2"])
        #expect(formulae.map(\.appID) == [.formula("jq"), .formula("multica-ai/tap/multica")])
        let jq = try #require(formulae.first)
        #expect(jq.installedVersion == "1.8.1")
        #expect(jq.isDependency)
        let multica = try #require(formulae.last)
        #expect(!multica.isDependency)
        #expect(multica.installedAt == Date(timeIntervalSince1970: 1_780_000_000))

        let casks = filesystem.casks(excluding: [])
        #expect(casks.map(\.appID) == [.cask("comfy")])
        #expect(casks.first?.installedVersion == "1.1.9")
        #expect(filesystem.casks(excluding: ["comfy"]).isEmpty)
    }
}
