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

    /// A refusal is recognized by the pane's name, so each translation of the message must name the pane as the
    /// translation of "App Management" does.
    @Test(arguments: ["de", "fr"])
    func appManagementRefusalsNameThePaneInEveryLanguage(language: String) throws {
        let catalogURL = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/BrewCore/Resources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: Any])
        func translation(of key: String) -> String? {
            let entry = strings[key] as? [String: Any]
            let localization = (entry?["localizations"] as? [String: Any])?[language] as? [String: Any]
            return (localization?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        let message = try #require(translation(of: AppManagementStatus.refusalMessage))
        let pane = try #require(translation(of: "App Management"))
        #expect(message.contains(pane))
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct ConsoleInputTests {
    @Test func runsATypedCommandAndShowsItsOutput() async throws {
        let commands = LineCollector()
        var homebrew = ScriptedBackend(kind: .homebrew)
        homebrew.consoleCommands = commands
        let model = HopperyModel.previewReplacing(backends: [.homebrew: homebrew, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        model.runConsoleCommand("brew info 'my app'")
        #expect(model.consoleCommand?.arguments == ["info", "my app"])
        model.runConsoleCommand("brew list")
        await waitUntil { model.consoleCommand == nil }
        #expect(commands.lines == ["info my app"], "one command at a time: the second line waited for nothing and was dropped")
        CommandJournal.shared.drain()
        #expect(CommandJournal.shared.entries.contains { $0.kind == .output && $0.text == "Output of info my app" })
    }

    @Test func aCommandTheBackendRefusesIsShownWithTheReason() async throws {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: ScriptedBackend(kind: .homebrew)])
        model.runConsoleCommand("brew install --cask firefox")
        await waitUntil { model.consoleCommand == nil }
        CommandJournal.shared.drain()
        // Other tests write to the same journal at the same time: look for the two lines, not at the end.
        let texts = CommandJournal.shared.entries.filter { $0.kind == .note }.map(\.text)
        let line = try #require(texts.lastIndex(of: "$ brew install --cask firefox"))
        #expect(texts[(line + 1)...].contains("No console"))
    }

    @Test func linesItWontRunAreAnsweredInTheConsole() throws {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: ScriptedBackend(kind: .homebrew)])
        model.runConsoleCommand("brew list | grep x")
        #expect(model.consoleCommand == nil)
        CommandJournal.shared.drain()
        // Other tests write to the same journal at the same time: look for the two lines, not at the end.
        let texts = CommandJournal.shared.entries.filter { $0.kind == .note }.map(\.text)
        let line = try #require(texts.lastIndex(of: "$ brew list | grep x"))
        #expect(texts[(line + 1)...].contains(ConsoleCommand.ParseError.shellSyntax("|").message))
    }
}

@Suite struct AppManagementProbeTests {
    @Test func aDownloadNobodyOpenedDoesntTell() {
        #expect(AppManagementProbe.isUnapprovedQuarantine("0381;6a1b2c3d;Homebrew Cask;"))
        #expect(!AppManagementProbe.isUnapprovedQuarantine("03c1;6a1b2c3d;Homebrew Cask;"))
        #expect(!AppManagementProbe.isUnapprovedQuarantine("garbage"))
    }
}

@Suite struct AppDataAccessProbeTests {
    /// A container whose app is gone makes macOS refuse without asking, which would read as "Don't Allow": only
    /// containers of other developers' apps that are on this Mac are looked at.
    @Test func looksOnlyAtContainersOfInstalledApps() throws {
        let containers = FileManager.default.temporaryDirectory.appending(path: "containers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: containers) }
        let installedOwner = UUID().uuidString, goneOwner = UUID().uuidString, noMetadata = UUID().uuidString
        let owners: [String: String?] = [
            "com.example.installed": nil, "com.example.gone": nil, "com.apple.Notes": nil,
            "com.benjaminhuebner.Hoppery": nil, installedOwner: "com.example.other", goneOwner: "com.example.removed",
            noMetadata: nil,
        ]
        for (name, owner) in owners {
            let container = containers.appending(path: name)
            try FileManager.default.createDirectory(at: container.appending(path: "Data"), withIntermediateDirectories: true)
            if let owner {
                let plist = try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": owner],
                                                               format: .binary, options: 0)
                try plist.write(to: container.appending(path: ".com.apple.containermanagerd.metadata.plist"))
            }
        }
        let installed: Set = ["com.example.installed", "com.example.other", "com.apple.Notes", "com.benjaminhuebner.Hoppery"]

        let folders = AppDataAccessProbe.dataFolders(in: containers) { installed.contains($0) }

        #expect(Set(folders.map { $0.deletingLastPathComponent().lastPathComponent }) == ["com.example.installed", installedOwner])
        #expect(folders.allSatisfy { $0.lastPathComponent == "Data" })
        #expect(AppDataAccessProbe.status(of: folders) == .allowed)
        #expect(AppDataAccessProbe.status(of: []) == .cannotTell)
    }

    /// The first place that exists tells; a refused one is "not allowed".
    @Test func fullDiskAccessIsReadFromTheFirstPlaceThatExists() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "fda-\(UUID().uuidString)")
        let open = root.appending(path: "open"), closed = root.appending(path: "closed"), file = root.appending(path: "file.db")
        try FileManager.default.createDirectory(at: open, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
            try? FileManager.default.removeItem(at: root)
        }
        let missing = root.appending(path: "missing").path

        #expect(AppDataAccessProbe.fullDiskAccessStatus(paths: [missing, open.path]) == .allowed)
        #expect(AppDataAccessProbe.fullDiskAccessStatus(paths: [missing, file.path]) == .allowed)
        #expect(AppDataAccessProbe.fullDiskAccessStatus(paths: [closed.path, open.path]) == .notAllowed)
        #expect(AppDataAccessProbe.fullDiskAccessStatus(paths: [missing]) == .cannotTell)
    }
}
