//
//  HousekeepingTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

/// Cleaning up after Homebrew and zerobrew: reading what they print, and the rule for dependencies.
@Suite("Housekeeping")
struct HousekeepingTests {
    let fakeTool = "/usr/bin/true"

    // MARK: Output

    @Test("The dry run's amount and items are read from Homebrew's real output")
    func dryRunOutput() {
        let result = HousekeepingOutput.homebrewCleanup(HousekeepingFixtures.cleanupDryRun)
        #expect(result.freedBytes == 666_600_000)
        #expect(result.removedItems == 8)
    }

    @Test("A cleanup's freed amount is in decimal units; no amount line means nothing was freed")
    func freedAmount() {
        #expect(HousekeepingOutput.homebrewCleanup(HousekeepingFixtures.cleanup).freedBytes == 1_200_000_000)
        #expect(HousekeepingOutput.homebrewCleanup(HousekeepingFixtures.cleanup).removedItems == 3)
        #expect(HousekeepingOutput.homebrewCleanup("").freedBytes == 0)
        #expect(HousekeepingOutput.homebrewCleanup("\u{1B}[34m==>\u{1B}[0m \u{1B}[1mThis operation has freed approximately 512KB of disk space.\u{1B}[0m").freedBytes == 512_000)
        #expect(HousekeepingOutput.homebrewCleanup("==> This operation has freed approximately 37B of disk space.").freedBytes == 37)
    }

    @Test("Autoremove's dry run lists full names under its heading; nothing printed means nothing to remove")
    func autoremoveList() {
        #expect(HousekeepingOutput.autoremoveCandidates(HousekeepingFixtures.autoremoveDryRun) == ["lame", "user/tools/libthing", "x264"])
        #expect(HousekeepingOutput.autoremoveCandidates("").isEmpty)
        #expect(HousekeepingOutput.autoremoveCandidates("Warning: something\nlame\n").isEmpty)
        #expect(HousekeepingOutput.autoremoveCandidates("==> Would autoremove 1 unneeded formula:\n--force\njq\n") == ["jq"])
    }

    @Test("What brew uninstall removed is summed from its Uninstalling lines")
    func uninstalledSize() {
        let result = HousekeepingOutput.uninstalled(HousekeepingFixtures.uninstallFormulae.components(separatedBy: "\r\n"))
        #expect(result.removedItems == 2)
        #expect(result.freedBytes == 6_600_000)
    }

    @Test("zerobrew's gc output is read leniently, and an amount it doesn't name stays unknown")
    func zerobrewOutput() {
        let named = HousekeepingOutput.zerobrewGarbageCollection("==> Removed 3 unreferenced store entries (freed 12.5 MB)")
        #expect(named.freedBytes == 12_500_000)
        #expect(named.removedItems == 3)
        #expect(HousekeepingOutput.zerobrewGarbageCollection("Reclaimed 1.5 MiB").freedBytes == 1_572_864)
        let silent = HousekeepingOutput.zerobrewGarbageCollection("==> Collecting garbage...\nDone.")
        #expect(silent.freedBytes == nil)
        #expect(silent.removedItems == 0)
    }

    // MARK: Commands

    @Test("Cleanup runs brew cleanup and reports what Homebrew freed")
    func cleanupRuns() async throws {
        let fake = FakeExecutor(["cleanup": .init(output: HousekeepingFixtures.cleanup)])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let recorder = EventRecorder()
        let result = try await brew.cleanUp(automatic: false, reporter: recorder.reporter)
        #expect(fake.argumentLines == ["cleanup"])
        #expect(fake.commands.first?.environment["HOMEBREW_NO_AUTOREMOVE"] == "1")
        #expect(result?.freedBytes == 1_200_000_000)
        #expect(recorder.outputs.contains { $0.hasPrefix("Removing: ") })
    }

    @Test("A cleanup Homebrew refuses outright is an error; one that freed something before a permission problem isn't")
    func cleanupFailure() async throws {
        let refused = FakeExecutor(["cleanup": .init(exitCode: 1, stderr: "Error: Something unexpected.")])
        await #expect(throws: BrewError.self) {
            _ = try await HomebrewBackend(executablePath: fakeTool, executor: refused).cleanUp(automatic: false, reporter: .discard)
        }
        let partial = FakeExecutor(["cleanup": .init(exitCode: 1, output: HousekeepingFixtures.cleanup,
                                                     stderr: "Error: Could not cleanup old kegs! Fix your permissions on:\n  /opt/homebrew/Cellar/node/24.1.0")])
        let result = try await HomebrewBackend(executablePath: fakeTool, executor: partial).cleanUp(automatic: false, reporter: .discard)
        #expect(result?.freedBytes == 1_200_000_000)
        #expect(refused.unscripted.isEmpty && partial.unscripted.isEmpty)
    }

    @Test("The estimate is the dry run's amount")
    func estimate() async {
        let fake = FakeExecutor(["cleanup --dry-run": .init(output: HousekeepingFixtures.cleanupDryRun)])
        #expect(await HomebrewBackend(executablePath: fakeTool, executor: fake).cleanupEstimate() == 666_600_000)
        let failing = FakeExecutor([:])
        #expect(await HomebrewBackend(executablePath: fakeTool, executor: failing).cleanupEstimate() == nil)
    }

    @Test("HOMEBREW_NO_INSTALL_CLEANUP in the environment or a brew.env file turns the automatic cleanup off")
    func userOptOut() throws {
        let home = try TemporaryDirectory()
        let prefix = try TemporaryDirectory()
        #expect(!HomebrewBackend.cleanupTurnedOff(prefix: prefix.url.path, home: home.url.path, environment: [:]))
        #expect(HomebrewBackend.cleanupTurnedOff(prefix: prefix.url.path, home: home.url.path,
                                                 environment: ["HOMEBREW_NO_INSTALL_CLEANUP": "1"]))
        let config = home.url.appending(path: ".homebrew")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try "HOMEBREW_NO_ANALYTICS=1\nHOMEBREW_NO_INSTALL_CLEANUP=1\n".write(to: config.appending(path: "brew.env"), atomically: true, encoding: .utf8)
        #expect(HomebrewBackend.cleanupTurnedOff(prefix: prefix.url.path, home: home.url.path, environment: [:]))
    }

    // MARK: The dependency rule

    @Test("Removing a formula also removes the dependencies only it needed, and no other orphan")
    func formulaUninstallRemovesItsOrphans() async throws {
        let fake = FakeExecutor([
            "info --json=v2 --formula ffmpeg": .init(output: HousekeepingFixtures.ffmpegInfo),
            "uninstall --formula ffmpeg": .init(output: "Uninstalling /opt/homebrew/Cellar/ffmpeg/8.0... (284 files, 52.1MB)\r\n"),
            "autoremove --dry-run": .init(output: HousekeepingFixtures.autoremoveDryRun),
            "uninstall --formula lame x264": .init(output: HousekeepingFixtures.uninstallFormulae),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let recorder = EventRecorder()
        try await brew.uninstall(token: "ffmpeg", kind: .formula, removeData: false, reporter: recorder.reporter)
        // user/tools/libthing is an orphan too, but not one of ffmpeg's: it stays for the user to decide.
        #expect(fake.argumentLines == ["info --json=v2 --formula ffmpeg", "uninstall --formula ffmpeg",
                                       "autoremove --dry-run", "uninstall --formula lame x264"])
        #expect(fake.commands.allSatisfy { $0.environment["HOMEBREW_NO_AUTOREMOVE"] == "1" })
        #expect(recorder.outputs.contains("Also removing what only ffmpeg needed: lame and x264."))
        #expect(recorder.progress.last == 1)
    }

    @Test("A dependency something else still needs isn't on Homebrew's list, so it stays")
    func neededDependencyStays() async throws {
        let fake = FakeExecutor([
            "info --json=v2 --formula ffmpeg": .init(output: HousekeepingFixtures.ffmpegInfo),
            "uninstall --formula ffmpeg": .init(output: "Uninstalling ffmpeg\r\n"),
            "autoremove --dry-run": .init(output: ""),
        ])
        try await HomebrewBackend(executablePath: fakeTool, executor: fake)
            .uninstall(token: "ffmpeg", kind: .formula, removeData: false, reporter: .discard)
        #expect(fake.argumentLines == ["info --json=v2 --formula ffmpeg", "uninstall --formula ffmpeg", "autoremove --dry-run"])
    }

    @Test("A cask's formula dependencies go with it; a cask without any asks nothing more")
    func caskDependencies() async throws {
        let fake = FakeExecutor([
            "info --json=v2 --cask gqrx": .init(output: HousekeepingFixtures.caskWithFormulaInfo),
            "info --json=v2 --formula libusb": .init(output: HousekeepingFixtures.libusbInfo),
            "uninstall --cask gqrx": .init(output: "==> Uninstalling Cask gqrx\r\n"),
            "autoremove --dry-run": .init(output: "==> Would autoremove 1 unneeded formula:\nlibusb\n"),
            "uninstall --formula libusb": .init(output: "Uninstalling /opt/homebrew/Cellar/libusb/1.0.29... (23 files, 578.9KB)\r\n"),
        ])
        try await HomebrewBackend(executablePath: fakeTool, executor: fake)
            .uninstall(token: "gqrx", kind: .cask, removeData: false, reporter: .discard)
        #expect(fake.argumentLines.last == "uninstall --formula libusb")

        let plain = FakeExecutor([
            "info --json=v2 --cask firefox": .init(output: HousekeepingFixtures.caskWithoutFormulaInfo),
            "uninstall --cask firefox": .init(output: "==> Uninstalling Cask firefox\r\n"),
        ])
        try await HomebrewBackend(executablePath: fakeTool, executor: plain)
            .uninstall(token: "firefox", kind: .cask, removeData: false, reporter: .discard)
        #expect(plain.argumentLines == ["info --json=v2 --cask firefox", "uninstall --cask firefox"])
    }

    @Test("When the dependencies can't be read, only the package is removed")
    func unreadableDependencies() async throws {
        let fake = FakeExecutor(["uninstall --formula jq": .init(output: "Uninstalling jq\r\n")])
        try await HomebrewBackend(executablePath: fakeTool, executor: fake)
            .uninstall(token: "jq", kind: .formula, removeData: false, reporter: .discard)
        #expect(fake.argumentLines == ["info --json=v2 --formula jq", "uninstall --formula jq"])
    }

    @Test("Removing the listed dependencies takes only those Homebrew still calls unneeded")
    func removeListedDependencies() async throws {
        let fake = FakeExecutor([
            "autoremove --dry-run": .init(output: "==> Would autoremove 2 unneeded formulae:\nlame\nx264\n"),
            "uninstall --formula x264": .init(output: "Uninstalling /opt/homebrew/Cellar/x264/r3222... (11 files, 4.4MB)\r\n"),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        // "oniguruma" was on the list the user saw, but something needs it again since.
        let result = try await brew.removeDependencies(["x264", "oniguruma"], reporter: .discard)
        #expect(fake.argumentLines == ["autoremove --dry-run", "uninstall --formula x264"])
        #expect(result.freedBytes == 4_400_000)
    }

    @Test("zerobrew cleans up with zb gc")
    func zerobrewGarbageCollection() async throws {
        let root = try TemporaryRoot()
        let fake = FakeExecutor(["gc": .init(output: "Removed 2 store entries, freed 3.0 MB\r\n")])
        let zb = ZerobrewBackend(executablePath: fakeTool, executor: fake, root: root.path)
        let result = try await zb.cleanUp(automatic: true, reporter: .discard)
        #expect(fake.argumentLines == ["gc"])
        #expect(result?.freedBytes == 3_000_000)
    }
}
