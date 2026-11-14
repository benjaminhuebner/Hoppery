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
