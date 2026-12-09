//
//  CancellationTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Synchronization
import Testing

/// Cancelling an operation: stop only before the point of no return, then let the tool finish.
@Suite("Cancellation", .timeLimit(.minutes(1)))
struct CancellationTests {
    private func command(_ arguments: [String]) -> ShellCommand {
        ShellCommand(executable: "/usr/bin/true", arguments: arguments, usePTY: true)
    }

    // MARK: Point of no return

    @Test("Homebrew is committed once it installs, not while it downloads")
    func homebrewCommit() {
        var parser = BrewOutputParser(tool: .homebrew, activity: .upgrade)
        _ = parse(Fixtures.brewRectangleDownloadPTY, into: &parser)
        #expect(!parser.isCommitted)
        _ = parser.consume(lines: ["==> Upgrading rectangle", "  2.0.3 -> 2.0.4"])
        #expect(parser.isCommitted)

        for heading in ["Installing Cask rectangle", "Pouring jq--1.8.1.arm64_tahoe.bottle.tar.gz",
                        "Backing App 'Firefox.app' up to '/opt/homebrew/Caskroom/firefox/137.0.2/Firefox.app'",
                        "Removing App '/Applications/Firefox.app'", "Moving App 'Firefox.app' to '/Applications/Firefox.app'",
                        "Running installer for zoom with `sudo` (which may request your password)..."] {
            var install = BrewOutputParser(tool: .homebrew, activity: .install)
            _ = install.consume(lines: ["==> Fetching downloads for: x", "==> \(heading)"])
            #expect(install.isCommitted, "\(heading)")
        }

        var update = BrewOutputParser(tool: .homebrew, activity: .maintenance)
        _ = update.consume(lines: ["==> Updating Homebrew...", "Updated 2 taps (homebrew/core and homebrew/cask)."])
        #expect(!update.isCommitted)
    }

    @Test("zerobrew is committed once a package is unpacked; uninstalls always are")
    func zerobrewCommit() {
        var parser = BrewOutputParser(tool: .zerobrew, activity: .install)
        _ = parser.consume(lines: ["==> Installing jq...", "==> Downloading and installing formulas...",
                                   "    jq               ━━━━╸━━━━━━━━━━━━━━━━━━━━ 100.00 KiB/860.00 KiB    2s"])
        #expect(!parser.isCommitted)
        _ = parser.consume(lines: ["    jq               ⠸ unpacking..."])
        #expect(parser.isCommitted)

        #expect(BrewOutputParser(tool: .zerobrew, activity: .uninstall).isCommitted)
        #expect(BrewOutputParser(tool: .homebrew, action: .uninstall).isCommitted)
        #expect(!BrewOutputParser(tool: .zerobrew, activity: .upgrade).isCommitted)
    }

    // MARK: StreamedCommand

    @Test("A cancel before the point of no return stops the command")
    func cancelBeforeCommit() async throws {
        let executor = FakeExecutor([
            "install --cask rectangle": .init(output: "==> Fetching downloads for: rectangle\r\n", hold: .seconds(30)),
        ])
        let task = Task {
            try await StreamedCommand.run(command(["install", "--cask", "rectangle"]), executor: executor,
                                          parser: BrewOutputParser(tool: .homebrew, activity: .install),
                                          token: "rectangle", reporter: .discard)
        }
        for await _ in executor.holding.stream { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(executor.sawCancel)
    }

    @Test("A cancel after the point of no return lets the command finish and reports its real result")
    func cancelAfterCommit() async throws {
        let executor = FakeExecutor([
            "install --cask rectangle": .init(output: "==> Moving App 'Rectangle.app' to '/Applications/Rectangle.app'\r\n",
                                              waitsForRelease: true),
        ])
        let recorder = EventRecorder()
        let task = Task {
            try await StreamedCommand.run(command(["install", "--cask", "rectangle"]), executor: executor,
                                          parser: BrewOutputParser(tool: .homebrew, activity: .install),
                                          token: "rectangle", reporter: recorder.reporter)
        }
        for await _ in executor.holding.stream { break }
        task.cancel()
        executor.release()
        let outcome = try await task.value
        #expect(outcome.result.succeeded)
        #expect(!executor.sawCancel)
        #expect(recorder.outputs.contains(StreamedCommand.finishingNotice))
    }

    @Test("Uninstalls are never interrupted once started, but don't start when already cancelled")
    func uninstallIsNeverInterrupted() async throws {
        let executor = FakeExecutor(["uninstall jq": .init(output: "==> Uninstalling jq...\r\n", waitsForRelease: true)])
        let task = Task {
            try await StreamedCommand.run(command(["uninstall", "jq"]), executor: executor,
                                          parser: BrewOutputParser(tool: .zerobrew, activity: .uninstall),
                                          token: "jq", reporter: .discard)
        }
        for await _ in executor.holding.stream { break }
        task.cancel()
        executor.release()
        #expect(try await task.value.result.succeeded)
        #expect(!executor.sawCancel)

        let fake = FakeExecutor([:])
        let early = Task {
            try? await Task.sleep(for: .seconds(30))  // returns as soon as the task is cancelled
            return try await StreamedCommand.run(command(["uninstall", "jq"]), executor: fake,
                                                 parser: BrewOutputParser(tool: .zerobrew, activity: .uninstall),
                                                 token: "jq", reporter: .discard)
        }
        early.cancel()
        await #expect(throws: CancellationError.self) { try await early.value }
        #expect(fake.commands.isEmpty)
    }

    // MARK: TerminalProcess (real, harmless processes in a temporary folder)

    @Test("Cancel interrupts the process group with SIGINT")
    func terminalCancelSendsInterrupt() async throws {
        let directory = try TemporaryDirectory()
        let marker = directory.url.appending(path: "interrupted")
        let ready = AsyncStream<Void>.makeStream()
        // sh runs its INT trap after the foreground sleep (same process group) died of SIGINT too.
        let script = "trap 'echo yes > \"$0\"; exit 0' INT; echo ready; /bin/sleep 30"
        let command = ShellCommand(executable: "/bin/sh", arguments: ["-c", script, marker.path], usePTY: true)
        let task = Task {
            try await TerminalProcess.run(command) { line in
                if line.text.contains("ready") { ready.continuation.yield() }
            }
        }
        for await _ in ready.stream { break }
        try await Task.sleep(for: .milliseconds(300))  // let sh start the foreground sleep
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // Only sh getting the signal would leave it waiting for sleep until SIGTERM 10 s later.
        #expect(ContinuousClock.now - start < .seconds(8))
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test("A cancel that lands before launch never starts the command")
    func terminalCancelBeforeLaunch() async throws {
        let directory = try TemporaryDirectory()
        let marker = directory.url.appending(path: "started")
        let command = ShellCommand(executable: "/usr/bin/touch", arguments: [marker.path], usePTY: true)
        let task = Task {
            try? await Task.sleep(for: .seconds(30))  // returns as soon as the task is cancelled
            return try await TerminalProcess.run(command) { _ in }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }
}
