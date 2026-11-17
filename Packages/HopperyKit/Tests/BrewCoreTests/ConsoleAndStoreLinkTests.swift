//
//  ConsoleAndStoreLinkTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite struct ConsoleCommandTests {
    private func parsed(_ line: String) -> ConsoleCommand? {
        try? ConsoleCommand.parse(line).get()
    }

    private func error(_ line: String) -> ConsoleCommand.ParseError? {
        if case .failure(let error) = ConsoleCommand.parse(line) { return error }
        return nil
    }

    @Test func splitsLikeAShellWithoutExpanding() {
        #expect(parsed("brew info --cask firefox") == ConsoleCommand(manager: .homebrew, arguments: ["info", "--cask", "firefox"]))
        #expect(parsed("  brew   search 'visual studio'  ")?.arguments == ["search", "visual studio"])
        #expect(parsed(#"brew search "a \"b\" c""#)?.arguments == ["search", #"a "b" c"#])
        #expect(parsed(#"brew search a\ b"#)?.arguments == ["search", "a b"])
        #expect(parsed("brew search ''")?.arguments == ["search", ""])
        #expect(parsed("brew search '$HOME|x'")?.arguments == ["search", "$HOME|x"], "quoted characters are text")
        #expect(parsed("zb list") == ConsoleCommand(manager: .zerobrew, arguments: ["list"]))
        #expect(parsed("/opt/homebrew/bin/brew --version")?.manager == .homebrew)
    }

    @Test func refusesWhatOnlyAShellOrATerminalCouldDo() {
        #expect(error("") == .empty)
        #expect(error("   ") == .empty)
        #expect(error("ls -la") == .unknownProgram("ls"))
        #expect(error("sudo brew install x") == .sudo)
        #expect(error("brew list | grep x") == .shellSyntax("|"))
        #expect(error("brew list > out.txt") == .shellSyntax(">"))
        #expect(error("brew info $(whoami)") == .shellSyntax("$"))
        #expect(error("brew update; brew upgrade") == .shellSyntax(";"))
        #expect(error("brew info 'firefox") == .unbalancedQuote)
        #expect(error("brew sh") == .needsTerminal("brew sh"))
        #expect(error("brew bundle exec ruby") == .needsTerminal("brew bundle exec"))
        #expect(error("brew --verbose edit wget") == .needsTerminal("brew edit"))
        #expect(parsed("brew bundle dump") != nil)
    }

    @Test func knowsWhichCommandsOnlyRead() {
        #expect(parsed("brew info firefox")?.mayChangeInstalled == false)
        #expect(parsed("brew list")?.mayChangeInstalled == false)
        #expect(parsed("brew install --cask firefox")?.mayChangeInstalled == true)
        #expect(parsed("brew upgrade")?.mayChangeInstalled == true)
        #expect(parsed("zb uninstall jq")?.mayChangeInstalled == true)
        #expect(parsed("brew install 'my tool'")?.displayString == "brew install 'my tool'")
    }
}

@Suite struct StoreLinkTests {
    @Test func macAppStoreLinksOpenTheAppStore() {
        var enrichment = AppEnrichment()
        #expect(enrichment.appStoreAppURL == nil)
        enrichment.appStoreURL = URL(string: "https://apps.apple.com/us/app/things-3/id904280696?mt=12&uo=4")
        #expect(enrichment.appStoreAppURL?.absoluteString == "macappstore://apps.apple.com/us/app/things-3/id904280696")
        enrichment.appStoreURL = URL(string: "https://example.com/app")
        #expect(enrichment.appStoreAppURL?.absoluteString == "https://example.com/app")
        enrichment.appStoreURL = URL(string: "file:///Applications/Things.app")
        #expect(enrichment.appStoreAppURL == nil, "only web addresses")
    }

    @Test func appStoreScreenshotsAtThumbnailSize() {
        let full = URL(string: "https://is1-ssl.mzstatic.com/image/thumb/Purple/v4/ab/cd/ef/x.png/2880x1800bb.jpg")!
        #expect(ScreenshotURL.sized(full, width: 935).absoluteString
            == "https://is1-ssl.mzstatic.com/image/thumb/Purple/v4/ab/cd/ef/x.png/935x584bb.jpg")
        #expect(ScreenshotURL.sized(full, width: 4000) == full, "never larger than it is")
        let other = URL(string: "https://raw.githubusercontent.com/a/b/HEAD/2880x1800bb.jpg")!
        #expect(ScreenshotURL.sized(other, width: 900) == other, "only Apple's image CDN renders sizes")
    }

    @Test func releaseVersions() {
        #expect(AppRelease(tag: "v1.4.2").version == "1.4.2")
        #expect(AppRelease(tag: "release-2.0").version == "2.0")
        #expect(AppRelease(tag: "version").version == "version")
        #expect(AppRelease(tag: "stable", name: "Clipper 3.1").version == "Clipper 3.1")
        #expect(AppRelease(tag: "vNext").version == "vNext")
    }

    @Test func appManagementRefusals() {
        #expect(AppManagementStatus.isRefusal(AppManagementStatus.refusalMessage))
        #expect(!AppManagementStatus.isRefusal("The download failed."))
    }
}

@MainActor @Suite struct ConsoleInputTests {
    @Test func runsATypedCommandAndShowsItsOutput() async throws {
        let commands = LineCollector()
        var homebrew = ScriptedBackend(kind: .homebrew)
        homebrew.consoleCommands = commands
        let model = HopperyModel.previewReplacing(backends: [.homebrew: homebrew, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        model.runConsoleCommand("brew info 'my app'")
        #expect(model.consoleCommand?.arguments == ["info", "my app"])
        model.runConsoleCommand("brew list")
        for _ in 0..<200 where model.consoleCommand != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.consoleCommand == nil)
        #expect(commands.lines == ["info my app"], "one command at a time: the second line waited for nothing and was dropped")
        CommandJournal.shared.drain()
        #expect(CommandJournal.shared.entries.contains { $0.kind == .output && $0.text == "Output of info my app" })
    }

    @Test func aCommandTheBackendRefusesIsShownWithTheReason() async throws {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: ScriptedBackend(kind: .homebrew)])
        model.runConsoleCommand("brew install --cask firefox")
        for _ in 0..<200 where model.consoleCommand != nil { try await Task.sleep(for: .milliseconds(10)) }
        CommandJournal.shared.drain()
        // Other tests write to the same journal at the same time: look for the two lines, not at the end.
        let texts = CommandJournal.shared.entries.filter { $0.kind == .note }.map(\.text)
        let line = try #require(texts.lastIndex(of: "$ brew install --cask firefox"))
        #expect(texts[(line + 1)...].contains("No console"))
    }

    @Test func linesItWontRunAreAnsweredInTheConsole() {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: ScriptedBackend(kind: .homebrew)])
        model.runConsoleCommand("brew list | grep x")
        #expect(model.consoleCommand == nil)
        CommandJournal.shared.drain()
        #expect(CommandJournal.shared.entries.last?.text == ConsoleCommand.ParseError.shellSyntax("|").message)
    }
}

@Suite struct AppManagementProbeTests {
    @Test func aDownloadNobodyOpenedDoesntTell() {
        #expect(AppManagementProbe.isUnapprovedQuarantine("0381;6a1b2c3d;Homebrew Cask;"))
        #expect(!AppManagementProbe.isUnapprovedQuarantine("03c1;6a1b2c3d;Homebrew Cask;"))
        #expect(!AppManagementProbe.isUnapprovedQuarantine("garbage"))
    }
}
