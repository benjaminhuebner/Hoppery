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

    /// A backend that reads no app bundles, so this Mac's apps don't change what `brew outdated` reports.
    private func homebrew(_ executor: FakeExecutor) -> HomebrewBackend {
        HomebrewBackend(executablePath: fakeTool, executor: executor, readApp: { _ in nil })
    }

    @Test("Homebrew install runs argv-only in a terminal and reports progress")
    func homebrewInstall() async throws {
        let fake = FakeExecutor([
            "install --cask rectangle": .init(output: Fixtures.brewRectangleDownloadPTY + Fixtures.brewRectangleInstallTailPTY),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let recorder = EventRecorder()
        try await brew.install(token: "rectangle", kind: .cask, reporter: recorder.reporter)
        #expect(fake.unscripted.isEmpty)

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

    @Test("Forgetting a removed app only drops Homebrew's record, with --force")
    func forgetRemovedApp() async throws {
        let cask = "example/tap/hoppery"
        let fake = FakeExecutor(["uninstall --cask --force \(cask)": .init()])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        try await brew.forgetRemovedApp(token: cask)
        #expect(fake.argumentLines == ["uninstall --cask --force example/tap/hoppery"])
        await #expect(throws: BrewError.self) { try await brew.forgetRemovedApp(token: "--zap") }
        #expect(fake.argumentLines.count == 1)
    }

    @Test("Homebrew uninstall with data uses --zap")
    func homebrewZap() async throws {
        let fake = FakeExecutor([
            // Read first: the formulae the cask depends on (`installedDependencies`). Firefox has none.
            "info --json=v2 --cask firefox": .init(output: HousekeepingFixtures.caskWithoutFormulaInfo),
            "uninstall --cask --zap firefox": .init(output: Fixtures.brewZapLines.joined(separator: "\r\n") + "\r\n"),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let recorder = EventRecorder()
        try await brew.uninstall(token: "firefox", kind: .cask, removeData: true, reporter: recorder.reporter)
        #expect(fake.argumentLines == ["info --json=v2 --cask firefox", "uninstall --cask --zap firefox"])
        #expect(recorder.phases.contains("Removing app data"))
    }

    @Test("Homebrew outdated combines outdated and installed info")
    func homebrewOutdated() async throws {
        let fake = FakeExecutor([
            "outdated --json=v2 --greedy-auto-updates": .init(output: Fixtures.brewOutdatedGreedyJSON),
            "info --json=v2 --installed --cask": .init(output: Fixtures.brewInfoInstalledJSON),
        ])
        let updates = try await homebrew(fake).outdatedPackages(includeSelfUpdating: true)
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
        // Without app bundles to read, the real-version filter keeps both.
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
        let updates = try await homebrew(fake).outdatedPackages(includeSelfUpdating: false)
        #expect(fake.unscripted.isEmpty)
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
        _ = try await homebrew(fake).outdatedPackages(includeSelfUpdating: false)
        let outdated = try #require(fake.commands.first { $0.arguments.first == "outdated" })
        #expect(outdated.arguments == ["outdated", "--json=v2"])
        #expect(outdated.environment["HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS"] == "1")
        // Only `brew outdated` gets it; installs and upgrades keep Homebrew's defaults.
        let info = try #require(fake.commands.first { $0.arguments.first == "info" })
        #expect(info.environment["HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS"] == nil)
    }

    @Test("Homebrew outdated surfaces command errors")
    func homebrewOutdatedError() async {
        let fake = FakeExecutor([
            "outdated --json=v2": .init(exitCode: 1, output: "", stderr: "Error: Refusing to load cask sikarugir from untrusted tap sikarugir-app/sikarugir.\n"),
            "info --json=v2 --installed --cask": .init(output: Fixtures.brewInfoInstalledJSON),
        ])
        let brew = homebrew(fake)
        let error = await #expect(throws: BrewError.self) {
            _ = try await brew.outdatedPackages(includeSelfUpdating: false)
        }
        // The tap, not Homebrew's Terminal command (`brew trust …`).
        #expect(error?.errorDescription == TapTrust.refusal(tap: "sikarugir-app/sikarugir"))
    }

    @Test("Homebrew detect notices an Xcode license agreement that isn't accepted")
    func homebrewDetectsXcodeLicense() async {
        let version = FakeExecutor.Reply(output: "Homebrew 7.0.13-138-g097e0b5\n")
        let xcode = FakeExecutor.Reply(output: "/Applications/Xcode.app/Contents/Developer\n")

        // `brew --version` works; `xcrun --find clang` is what brew.sh asks before every other command.
        let waiting = FakeExecutor([
            "--version": version,
            "--print-path": xcode,
            "--find clang": .init(exitCode: 69, stderr: "You have not agreed to the Xcode license agreements. Please run 'sudo xcodebuild -license' from within a Terminal window to review and agree to the Xcode and Apple SDKs license.\n"),
        ])
        let blocked = await HomebrewBackend(executablePath: fakeTool, executor: waiting).detect()
        #expect(blocked.isInstalled)
        #expect(blocked.blocker == .xcodeLicense)
        #expect(!blocked.isUsable)

        let accepted = FakeExecutor([
            "--version": version,
            "--print-path": xcode,
            "--find clang": .init(output: "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang\n"),
        ])
        let ready = await HomebrewBackend(executablePath: fakeTool, executor: accepted).detect()
        #expect(ready.blocker == nil)
        #expect(ready.isUsable)

        // Without developer tools `xcrun` isn't asked: macOS would offer to install them in a dialog.
        let none = FakeExecutor([
            "--version": version,
            "--print-path": .init(exitCode: 2, stderr: "xcode-select: error: unable to get active developer directory\n"),
        ])
        let withoutTools = await HomebrewBackend(executablePath: fakeTool, executor: none).detect()
        #expect(withoutTools.blocker == nil)
        #expect(!none.argumentLines.contains("--find clang"))
    }

    @Test("Homebrew detect parses the version")
    func homebrewDetect() async {
        let fake = FakeExecutor(["--version": .init(output: "Homebrew 7.0.13-138-g097e0b5\n")])
        let status = await HomebrewBackend(executablePath: fakeTool, executor: fake).detect()
        #expect(status.isInstalled)
        #expect(status.version == "7.0.13")
        #expect(status.supportedKinds == [.cask, .formula])

        let broken = FakeExecutor(["--version": .init(exitCode: 1, output: "", stderr: "Error: broken install\n")])
        let brokenStatus = await HomebrewBackend(executablePath: fakeTool, executor: broken).detect()
        #expect(!brokenStatus.isInstalled)
        #expect(brokenStatus.note?.contains("broken install") == true)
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

    @Test("zerobrew 0.4.2 uses zb upgrade")
    func zerobrewUpgrade() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor([
            "--version": .init(output: "zb 0.4.2\n"),
            "upgrade jq": .init(output: "==> Upgrading 1...\r\n    jq               ✓ upgraded\r\n"),
        ])
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: fake, root: root.path)
        try await zb.upgrade(token: "jq", kind: .formula, reporter: .discard)
        #expect(fake.argumentLines == ["--version", "upgrade jq"])
        #expect(zb.commandPreview(.upgrade, token: "jq", kind: .formula) == "zb upgrade jq")
    }

    @Test("zerobrew falls back to reinstalling when upgrade is an unknown subcommand")
    func zerobrewUpgradeFallback() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor([
            "upgrade jq": .init(exitCode: 2, output: "error: unrecognized subcommand 'upgrade'\r\n"),
            "uninstall jq": .init(output: "==> Uninstalling jq...\r\n"),
            "install jq": .init(output: Fixtures.zbInstallPTY),
        ])
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: fake, root: root.path)
        try await zb.upgrade(token: "jq", kind: .formula, reporter: .discard)
        #expect(fake.argumentLines == ["--version", "upgrade jq", "uninstall jq", "install jq"])
    }

    @Test("zerobrew installed packages and outdated")
    func zerobrewQueries() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor([
            "list": .init(output: Fixtures.zbList),
            "outdated --json": .init(output: Fixtures.zbOutdatedJSON),
        ])
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: fake, root: root.path)
        let installed = try await zb.installedPackages()
        #expect(installed.map(\.appID) == [.formula("jq"), .formula("oniguruma"), .cask("1password-cli")])
        #expect(installed.allSatisfy { $0.sourceID == .zerobrew })
        let updates = try await zb.outdatedPackages(includeSelfUpdating: false)
        #expect(updates.map(\.availableVersion) == ["1.8.1", "2.30.3"])
        #expect(updates.last?.kind == .cask)
    }

    @Test("zerobrew updates need approval when they'd reinstall (zb < 0.3.0 or unknown version)", arguments: [
        ("zb 0.2.1\n", true), ("zb 0.4.2\n", false), ("", true),
    ])
    func zerobrewOutdatedApproval(versionOutput: String, requiresApproval: Bool) async throws {
        let root = try TemporaryRoot()
        var replies: [String: FakeExecutor.Reply] = ["outdated --json": .init(output: Fixtures.zbOutdatedJSON)]
        if !versionOutput.isEmpty { replies["--version"] = .init(output: versionOutput) }
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: FakeExecutor(replies), root: root.path)
        let updates = try await zb.outdatedPackages(includeSelfUpdating: false)
        #expect(updates.count == 2)
        #expect(updates.allSatisfy { $0.requiresApproval == requiresApproval })
    }

    @Test("zerobrew 0.2.1 finishes the reinstall when cancelled after the uninstall")
    func zerobrewLegacyUpgradeIgnoresLateCancel() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor([
            "--version": .init(output: "zb 0.2.1\n"),
            "uninstall jq": .init(output: "==> Uninstalling jq...\r\n"),
            "install jq": .init(output: Fixtures.zbInstallPTY),
        ])
        let executor = CancellingExecutor(fake, cancelAfter: "uninstall jq")
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: executor, root: root.path)
        let recorder = EventRecorder()
        let gate = AsyncStream<Void>.makeStream()
        let task = Task {
            for await _ in gate.stream { break }
            try await zb.upgrade(token: "jq", kind: .formula, reporter: recorder.reporter)
        }
        executor.attach(task)
        gate.continuation.yield()

        try await task.value
        #expect(task.isCancelled)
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

    @Test("zerobrew setup refuses to take over another account's installation")
    func zerobrewSetupForeignOwner() async throws {
        let root = try TemporaryRoot(initialized: false)
        let rootPath = root.path
        let installer = ZerobrewInstaller(executor: FakeExecutor([:]), root: rootPath,
                                          foreignOwner: { $0 == rootPath ? "alice" : nil })
        let error = await #expect(throws: BrewError.self) {
            try await installer.prepareDirectories(reporter: .discard)
        }
        #expect(error?.errorDescription?.contains("“alice”") == true)
        #expect(!FileManager.default.fileExists(atPath: rootPath + "/db"))

        // A root owned by the current user is prepared without an administrator prompt (it's writable).
        #expect(ZerobrewInstaller.foreignOwner(of: rootPath) == nil)
        try await ZerobrewInstaller(executor: FakeExecutor([:]), root: rootPath).prepareDirectories(reporter: .discard)
        #expect(FileManager.default.fileExists(atPath: rootPath + "/db"))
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
