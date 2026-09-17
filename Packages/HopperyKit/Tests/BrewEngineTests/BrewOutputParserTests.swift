//
//  BrewOutputParserTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("Output parsing")
struct BrewOutputParserTests {
    // MARK: Byte progress

    @Test("Byte progress in decimal and binary units")
    func byteProgress() throws {
        let brew = try #require(BrewOutputParser.byteProgress(in: "Downloading  45.2MB/140.0MB"))
        #expect(brew.done == 45_200_000)
        #expect(brew.total == 140_000_000)

        let padded = try #require(BrewOutputParser.byteProgress(in: "Downloading 143.4KB/  5.0MB"))
        #expect(padded.done == 143_400)
        #expect(padded.total == 5_000_000)

        let indicatif = try #require(BrewOutputParser.byteProgress(in: "━━━━╸━━━   1.50 MiB/4.00 MiB   2s"))
        #expect(indicatif.done == 1_572_864.0)
        #expect(indicatif.total == 4_194_304.0)

        let unknownTotal = try #require(BrewOutputParser.byteProgress(in: "Downloading  16.1MB/-------"))
        #expect(abs(unknownTotal.done - 16_100_000) < 1)
        #expect(unknownTotal.total == nil)

        #expect(BrewOutputParser.byteProgress(in: "==> Installing Cask firefox") == nil)
        #expect(BrewOutputParser.byteCount(512, unit: "B") == 512)
        #expect(BrewOutputParser.byteCount(1, unit: "GiB") == 1_073_741_824)
    }

    @Test("Cask upgrade walks through download and replace phases")
    func caskUpgrade() {
        var parser = BrewOutputParser(tool: .homebrew, action: .upgrade)
        // In a terminal the in-progress frame ends with a redraw.
        let lines = Fixtures.brewUpgradeLines.map { ProcessLine(text: $0, stream: .stdout, isRedraw: $0.hasPrefix("⠙")) }
        let events = lines.flatMap { parser.consume($0) } + parser.finish()
        #expect(events.phases == ["Preparing", "Downloading", "Installing", "Moving to Applications", "Finishing"])
        let progress = events.progressValues
        #expect(progress.isNonDecreasing)
        #expect(progress.first == 0.5 * BrewOutputParser.downloadShare)
        #expect(progress.last == 0.97)
    }

    @Test("Uninstall with --zap reports removal phases with stepped progress")
    func zapUninstall() {
        var parser = BrewOutputParser(tool: .homebrew, action: .uninstallRemovingData)
        let events = parser.consume(lines: Fixtures.brewZapLines) + parser.finish()
        #expect(events.phases == ["Removing", "Quitting app", "Removing", "Cleaning up", "Removing app data"])
        let progress = events.progressValues
        #expect(progress.isNonDecreasing)
        #expect(progress.last == 0.9)
        #expect(events.logs.contains("~/Library/Caches/Firefox"))
    }

    @Test("Formula install: dependency pours step the progress")
    func formulaPours() {
        var parser = BrewOutputParser(tool: .homebrew, action: .install)
        let events = parser.consume(lines: [
            "==> Fetching downloads for: wget",
            "✔︎ Bottle wget (1.25.0_2)      Downloaded    1.6MB/  1.6MB",
            "==> Installing dependencies for wget: libunistring, gettext",
            "==> Installing wget dependency: libunistring",
            "==> Pouring libunistring--1.5.arm64_golden_gate.bottle.tar.gz",
            "🍺  /opt/homebrew/Cellar/libunistring/1.5: 77 files, 5.6MB",
            "==> Installing wget dependency: gettext",
            "==> Pouring gettext--1.0.arm64_golden_gate.bottle.tar.gz",
            "==> Installing wget",
            "==> Pouring wget--1.25.0_2.arm64_golden_gate.bottle.tar.gz",
            "🍺  /opt/homebrew/Cellar/wget/1.25.0_2: 92 files, 4.6MB",
        ]) + parser.finish()
        let progress = events.progressValues
        #expect(progress.isNonDecreasing)
        #expect(progress.contains { abs($0 - (0.86 + 0.1 / 3)) < 0.0001 })
        #expect(abs((progress.last ?? 0) - 0.96) < 0.0001)
        #expect(BrewOutputParser.dependencyCount(inHeading: "Installing dependencies for wget: libunistring, gettext") == 2)
        #expect(BrewOutputParser.dependencyCount(inHeading: "Installing wget") == nil)
    }

    @Test("Formula uninstall progress")
    func formulaUninstall() {
        var parser = BrewOutputParser(tool: .homebrew, action: .uninstall)
        _ = parser.consume(lines: ["Uninstalling /opt/homebrew/Cellar/jq/1.8.1... (24 files, 1.4MB)"])
        #expect(parser.progress == 0.9)
    }

    @Test("zerobrew error lines")
    func zerobrewErrors() {
        var parser = BrewOutputParser(tool: .zerobrew, action: .install)
        _ = parser.consume(lines: ["==> Installing nope...", "error: missing formula 'nope'"])
        #expect(parser.errorLines == ["missing formula 'nope'"])
    }
}
