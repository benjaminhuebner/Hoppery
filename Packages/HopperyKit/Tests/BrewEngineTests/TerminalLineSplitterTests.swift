//
//  TerminalLineSplitterTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
@testable import BrewEngine
import Testing

@Suite("Terminal line splitting")
struct TerminalLineSplitterTests {
    @Test("Homebrew's ESC[0G redraws become separate redraw lines, ANSI stripped")
    func brewCursorRedraws() {
        let lines = terminalLines(Fixtures.brewRectangleDownloadPTY)
        #expect(lines.first?.text == "==> Fetching downloads for: rectangle")
        #expect(lines.first?.isRedraw == false)

        let frames = lines.dropFirst()
        #expect(frames.count == 7)
        #expect(frames.dropLast().allSatisfy { $0.isRedraw })
        #expect(frames.first?.text.hasPrefix("⠚ Cask rectangle (2.0.4)") == true)
        #expect(frames.first?.text.hasSuffix("Downloading  12.3KB/  5.0MB") == true)
        #expect(frames.last?.text.hasPrefix("✔︎ Cask rectangle (2.0.4)") == true)
        #expect(frames.last?.isRedraw == false)
        #expect(lines.allSatisfy { !$0.text.contains("\u{1B}") })
    }

    @Test("Splitting doesn't depend on read boundaries", arguments: [1, 2, 3, 7, 64])
    func chunkBoundaries(chunkSize: Int) {
        let whole = terminalLines(Fixtures.brewRectangleDownloadPTY + Fixtures.brewOpensslMultiLinePTY)
        let chunked = terminalLines(Fixtures.brewRectangleDownloadPTY + Fixtures.brewOpensslMultiLinePTY,
                                    chunkSize: chunkSize)
        #expect(whole == chunked)
    }

    @Test("Multi-line frames: inner lines end with newlines, the frame with ESC[1F")
    func multiLineFrames() {
        let lines = terminalLines(Fixtures.brewOpensslMultiLinePTY)
        #expect(lines.map(\.text).first == "⠋ Bottle Manifest openssl@4 (4.1.0)")
        #expect(lines[0].isRedraw == false)
        #expect(lines[1].text == "⠋ Bottle openssl@4 (4.1.0)")
        #expect(lines[1].isRedraw == true)
    }

    @Test("CRLF split across reads is one line break, a lone CR is a redraw")
    func carriageReturns() {
        var splitter = TerminalLineSplitter()
        var lines = splitter.feed(Array("first\r".utf8))
        #expect(lines.isEmpty)
        lines += splitter.feed(Array("\nsecond\rthird\n".utf8))
        #expect(lines.map(\.text) == ["first", "second", "third"])
        #expect(lines.map(\.isRedraw) == [false, true, false])
    }

    @Test("indicatif redraws (cursor up + CR + erase line)")
    func indicatifRedraws() {
        let lines = terminalLines(Fixtures.zbInstallPTY)
        let texts = lines.map(\.text)
        #expect(texts.contains("==> Resolving dependencies (2 packages)..."))
        #expect(texts.contains { $0.hasPrefix("    jq ") && $0.contains("✓ installed") })
        #expect(texts.last == "==> Installed 2 packages in 1.84s")
        #expect(!texts.contains { $0.contains("\u{1B}") })
    }

    @Test("OSC titles, BEL and whitespace-only segments are dropped")
    func controlSequences() {
        let lines = terminalLines("\u{1B}]0;brew\u{07}hello\u{07}\r\n   \r\n\u{1B}[1mbold\u{1B}[0m\n")
        #expect(lines.map(\.text) == ["hello", "bold"])
    }

    @Test("A trailing partial line is delivered on flush")
    func flushPartial() {
        var splitter = TerminalLineSplitter()
        #expect(splitter.feed(Array("no newline at end".utf8)).isEmpty)
        #expect(splitter.flush().map(\.text) == ["no newline at end"])
    }
}
