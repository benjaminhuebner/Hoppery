//
//  ShellTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite(.timeLimit(.minutes(1))) struct ShellTests {
    @Test func quoting() {
        #expect(ShellCommand.quote("firefox") == "firefox")
        #expect(ShellCommand.quote("two words") == "'two words'")
        #expect(ShellCommand.quote("it's") == "'it'\\''s'")
        #expect(ShellCommand.quote("") == "''")
    }

    @Test func ansiStrip() {
        #expect(ANSI.strip("\u{1B}[1;32m==>\u{1B}[0m Installing") == "==> Installing")
        #expect(ANSI.strip("\u{1B}]0;title\u{07}text") == "text")
        #expect(ANSI.strip("abc\u{08}d") == "abd")
    }

    @Test func lineSplitterHandlesRedrawsAndPartialLines() {
        var splitter = LineSplitter()
        var lines = splitter.feed(Data("one\ntw".utf8), stream: .stdout)
        #expect(lines.map(\.text) == ["one"])
        lines = splitter.feed(Data("o\r\n 10%\r 20%\r".utf8), stream: .stdout)
        #expect(lines.map(\.text) == ["two", " 10%", " 20%"])
        #expect(lines.map(\.isRedraw) == [false, true, true])
        #expect(splitter.flush(stream: .stdout).isEmpty)
    }

    @Test func runCollectsOutputAndExitCode() async throws {
        let result = try await ProcessRunner.run(ShellCommand(executable: "/bin/sh", arguments: ["-c", "echo out; echo err >&2; exit 3"]))
        #expect(result.exitCode == 3)
        #expect(result.stdout == "out\n")
        #expect(result.stderr == "err\n")
        #expect(result.lastErrorLine == "err")
    }

    @Test func streamDeliversLinesInOrder() async throws {
        let collected = LineCollector()
        _ = try await ProcessRunner.stream(
            ShellCommand(executable: "/bin/sh", arguments: ["-c", "for i in 1 2 3; do echo line$i; done"])
        ) { collected.append($0.text) }
        #expect(collected.lines == ["line1", "line2", "line3"])
    }

    @Test func cancellationTerminatesProcess() async throws {
        let start = Date()
        let task = Task {
            try await ProcessRunner.run(ShellCommand(executable: "/bin/sleep", arguments: ["30"]))
        }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func timeoutStopsProcess() async throws {
        let start = ContinuousClock.now
        await #expect(throws: BrewError.timedOut("sleep 30")) {
            try await ProcessRunner.run(ShellCommand(executable: "/bin/sleep", arguments: ["30"]), timeout: .milliseconds(300))
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func launchFailureThrows() async {
        await #expect(throws: BrewError.self) {
            try await ProcessRunner.run(ShellCommand(executable: "/nonexistent/tool"))
        }
    }

    @Test func preCancelledRunDoesNotLaunch() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "hoppery-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let start = ContinuousClock.now
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ProcessRunner.run(ShellCommand(
                executable: "/bin/sh", arguments: ["-c", "touch \"$1\"", "sh", marker.path]
            ))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .milliseconds(500))
        // A launched shell would have touched it by now.
        try await Task.sleep(for: .milliseconds(300))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test(arguments: [
        ("0:17: execution error: User canceled. (-128)", true),
        ("0:17: execution error: Von Benutzer:in abgebrochen. (-128)\n", true),
        ("0:133: execution error: mv: /tmp/Hoppery-1A2B3C4D-128F-4E00/Foo.app: Permission denied (1)", false),
        ("0:40: execution error: installer: offset -128 out of range (1)", false),
    ])
    func adminCancelIsRecognizedByItsCode(stderr: String, isCancel: Bool) {
        #expect(AdminRunner.isUserCancel(stderr: stderr) == isCancel)
    }

    /// Without the helper, administrator steps run through sudo with Hoppery's askpass dialog: the script is one
    /// argument (never a quoted string for a shell Hoppery starts), sudo asks every time, and the dialog says why.
    @Test func sudoFallbackAsksWithHopperyDialog() {
        let script = "/usr/sbin/installer -pkg '/tmp/a b.pkg' -target /"
        let askpass = URL(fileURLWithPath: "/Users/tester/Library/Application Support/Hoppery/askpass")
        let command = AdminRunner.sudoCommand(script, askpass: askpass, prompt: "Hoppery wants to install Homebrew.")
        #expect(command.executable == "/usr/bin/sudo")
        #expect(command.arguments == ["-A", "-k", "--", "/bin/sh", "-c", script])
        #expect(command.environment["SUDO_ASKPASS"] == askpass.path)
        #expect(command.environment[AdminRunner.askpassMessageVariable] == "Hoppery wants to install Homebrew.")
    }

    /// sudo 1.9 when the askpass program exits without a password, and after three wrong ones.
    @Test(arguments: [
        ("sudo: no password was provided\nsudo: a password is required\n", true),
        ("sudo: 3 incorrect password attempts\n", false),
        ("installer: Error - the package path specified was invalid\n", false),
    ])
    func sudoCancelIsRecognized(stderr: String, isCancel: Bool) {
        #expect(AdminRunner.isSudoCancel(stderr: stderr) == isCancel)
    }

    /// A root script's failure line is only ever a sentence Hoppery wrote: sudo's, mv's or installer's own lines
    /// (with their paths) stay in the output and the console.
    @Test(arguments: [
        ("Sorry, try again.\nsudo: 3 incorrect password attempts\n", AdminRunner.passwordNotAccepted),
        ("mv: rename /Applications/Foo.app to /Users/me/.Trash/Foo.app: Operation not permitted\n", AdminRunner.stepFailed),
        ("installer: Error - the package path specified was invalid: '/private/tmp/x/Homebrew.pkg'.\n", AdminRunner.stepFailed),
        ("Couldn’t move “Cache.db” to the Trash because it changed after Hoppery checked it. Try again.\n",
         "Couldn’t move “Cache.db” to the Trash because it changed after Hoppery checked it. Try again."),
        ("/usr/sbin/softwareupdate: No such file\nCouldn’t start this step. Try again.\n", "Couldn’t start this step. Try again."),
        ("", AdminRunner.stepFailed),
    ])
    func rootScriptFailureLine(stderr: String, expected: String) {
        let lines = stderr.split(whereSeparator: \.isNewline).map(String.init)
        #expect(AdminRunner.failureMessage(errorLines: lines) == expected)
    }
}
