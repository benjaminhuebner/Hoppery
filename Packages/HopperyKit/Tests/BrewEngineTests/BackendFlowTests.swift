//
//  BackendFlowTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

/// Backends driven by recorded transcripts instead of real processes.
@Suite("Backend flows")
struct BackendFlowTests {
    // `/usr/bin/true` stands in for brew/zb so executable lookup succeeds; the fake executor answers.
    let fakeTool = "/usr/bin/true"

    @Test("Homebrew install runs argv-only in a terminal and reports progress")
    func homebrewInstall() async throws {
        let fake = FakeExecutor([
            "install --cask rectangle": .init(output: Fixtures.brewRectangleDownloadPTY + Fixtures.brewRectangleInstallTailPTY),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let recorder = EventRecorder()
        try await brew.install(token: "rectangle", kind: .cask, reporter: recorder.reporter)

        // The first command: Homebrew's own packages skip the trust check.
        let command = try #require(fake.commands.first)
        #expect(command.usePTY)
        // Nothing of Rectangle in the stand-in brew's Caskroom (`/usr/Caskroom`), so `install`, not `reinstall`.
        #expect(command.arguments == ["install", "--cask", "rectangle"])
        #expect(command.environment["HOMEBREW_NO_ASK"] == "1")
        #expect(recorder.commands == ["true install --cask rectangle"])
        #expect(recorder.progress.last == 1)
        #expect(recorder.phases.contains("Moving to Applications"))
        #expect(recorder.outputs.contains("🍺  rectangle was successfully installed!"))
    }

    @Test("Option-like tokens are rejected before anything runs")
    func rejectsOptionTokens() async {
        let fake = FakeExecutor([:])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        await #expect(throws: BrewError.self) {
            try await brew.uninstall(token: "--force", kind: .cask, removeData: false, reporter: .discard)
        }
        await #expect(throws: BrewError.self) {
            try await brew.adopt(token: "jq", kind: .formula, reporter: .discard)
        }
        #expect(fake.commands.isEmpty)
    }

    @Test("Homebrew outdated combines outdated and installed info")
    func homebrewOutdated() async throws {
        let fake = FakeExecutor([
            "outdated --json=v2 --greedy-auto-updates": .init(output: Fixtures.brewOutdatedGreedyJSON),
            "info --json=v2 --installed --cask": .init(output: Fixtures.brewInfoInstalledJSON),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let updates = try await brew.outdatedPackages(includeSelfUpdating: true)
        #expect(Set(fake.argumentLines) == ["outdated --json=v2 --greedy-auto-updates", "info --json=v2 --installed --cask"])
        let outdated = try #require(fake.commands.first { $0.arguments.first == "outdated" })
        #expect(outdated.environment["HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS"] == nil)
        let chatgpt = try #require(updates.first { $0.token == "chatgpt" })
        #expect(chatgpt.isSelfUpdating)
        #expect(updates.contains { $0.appID == .formula("cameroncooke/axe/axe") })
        #expect(!updates.contains { $0.token == "boost" })
    }

    @Test("Homebrew outdated flags casks whose upgrade needs administrator rights")
    func homebrewOutdatedNeedsAdministrator() async throws {
        let outdated = """
        {"formulae": [], "casks": [
          {"name": "zoom", "installed_versions": ["6.5.0"], "current_version": "6.6.0", "pinned": false},
          {"name": "example-app", "installed_versions": ["0.91"], "current_version": "0.92", "pinned": false}
        ]}
        """
        // No installed app bundles match these, so the real-version filter keeps both.
        let info = """
        {"formulae": [], "casks": [
          {"token": "zoom", "full_token": "zoom", "tap": "homebrew/cask", "installed": "6.5.0",
           "artifacts": [{"uninstall": [{"launchctl": ["us.zoom.updater"], "pkgutil": "us.zoom.pkg.videomeeting"}]},
                         {"pkg": ["zoomusInstallerFull.pkg"]}]},
          {"token": "example-app", "full_token": "example-app", "tap": "homebrew/cask", "installed": "0.91",
           "artifacts": [{"uninstall": [{"quit": "com.example.HopperyTestApp"}]},
                         {"app": ["Hoppery Test Example.app"]}]}
        ]}
        """
        let fake = FakeExecutor([
            "outdated --json=v2": .init(output: outdated),
            "info --json=v2 --installed --cask": .init(output: info),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let updates = try await brew.outdatedPackages(includeSelfUpdating: false)
        #expect(updates.map(\.token).sorted() == ["example-app", "zoom"])
        #expect(updates.filter(\.needsAdministrator).map(\.token) == ["zoom"])
        // Only automatic passes hold it back: it isn't an update the user has to approve.
        #expect(updates.allSatisfy { !$0.requiresApproval })
    }

    @Test("Homebrew outdated without self-updating apps keeps stale auto_updates casks out")
    func homebrewOutdatedNonGreedy() async throws {
        let fake = FakeExecutor([
            "outdated --json=v2": .init(output: #"{"formulae": [], "casks": []}"#),
            "info --json=v2 --installed --cask": .init(output: Fixtures.brewInfoInstalledJSON),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        _ = try await brew.outdatedPackages(includeSelfUpdating: false)
        let outdated = try #require(fake.commands.first { $0.arguments.first == "outdated" })
        #expect(outdated.arguments == ["outdated", "--json=v2"])
        #expect(outdated.environment["HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS"] == "1")
        // Only `brew outdated` gets it; installs and upgrades keep Homebrew's defaults.
        let info = try #require(fake.commands.first { $0.arguments.first == "info" })
        #expect(info.environment["HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS"] == nil)
    }

    // MARK: zerobrew

    @Test("zerobrew 0.2.1 upgrades by reinstalling; previews say so")
    func zerobrewLegacyUpgrade() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor([
            "--version": .init(output: "zb 0.2.1\n"),
            "uninstall jq": .init(output: "==> Uninstalling jq...\r\n"),
            "install jq": .init(output: Fixtures.zbInstallPTY),
        ])
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: fake, root: root.path)
        let status = await zb.detect()
        #expect(status.isInstalled)
        #expect(status.version == "0.2.1")
        // Binary-only casks too; the catalog decides which casks qualify.
        #expect(status.supportedKinds == [.formula, .cask])
        #expect(zb.commandPreview(.upgrade, token: "jq", kind: .formula) == "zb uninstall jq && zb install jq")

        let recorder = EventRecorder()
        try await zb.upgrade(token: "jq", kind: .formula, reporter: recorder.reporter)
        #expect(fake.argumentLines == ["--version", "uninstall jq", "install jq"])
        #expect(recorder.progress.last == 1)
    }

    @Test("zerobrew 0.2.1 reinstall doesn't start when cancelled first")
    func zerobrewLegacyUpgradeEarlyCancel() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor(["--version": .init(output: "zb 0.2.1\n")])
        let executor = CancellingExecutor(fake, cancelAfter: "--version")
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: executor, root: root.path)
        let gate = AsyncStream<Void>.makeStream()
        let task = Task {
            for await _ in gate.stream { break }
            try await zb.upgrade(token: "jq", kind: .formula, reporter: .discard)
        }
        executor.attach(task)
        gate.continuation.yield()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(fake.argumentLines == ["--version"])
    }

    @Test("zerobrew setup reuses a working zb instead of downloading another copy")
    func zerobrewSetupReusesExecutable() async throws {
        let root = try TemporaryRoot(initialized: false)
        let fake = FakeExecutor([
            "init": .init(output: "==> Initialization complete!\r\n"),
            "--version": .init(output: "zb 0.2.1\n"),
        ])
        let installer = ZerobrewInstaller(executor: fake, root: root.path)
        let recorder = EventRecorder()
        try await installer.install(existingExecutable: fakeTool, reporter: recorder.reporter)

        #expect(fake.argumentLines == ["init", "--version"])
        let initCommand = try #require(fake.commands.first)
        #expect(initCommand.executable == fakeTool)
        #expect(initCommand.environment["ZEROBREW_BIN"] == "/usr/bin")
        #expect(initCommand.environment["ZEROBREW_ROOT"] == root.path)
        #expect(!recorder.phases.contains("Downloading zerobrew"))
        #expect(FileManager.default.fileExists(atPath: root.path + "/db"))
        #expect(recorder.progress.last == 1)
    }

    @Test("zerobrew without setup: not installed, no queries, clear install error")
    func zerobrewNotInitialized() async throws {
        let root = try TemporaryRoot(initialized: false)
        let fake = FakeExecutor(["--version": .init(output: "zb 0.4.2\n")])
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: fake, root: root.path)
        let status = await zb.detect()
        #expect(!status.isInstalled)
        #expect(status.version == "0.4.2")
        #expect(try await zb.installedPackages().isEmpty)
        let error = await #expect(throws: BrewError.self) {
            try await zb.install(token: "jq", kind: .formula, reporter: .discard)
        }
        #expect(error?.errorDescription?.contains("isn’t set up yet") == true)
        await #expect(throws: BrewError.self) {
            try await zb.adopt(token: "firefox", kind: .cask, reporter: .discard)
        }
    }
}
