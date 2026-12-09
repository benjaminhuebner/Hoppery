//
//  LockRetryTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

/// Another Homebrew process holds a lock: wait and try again instead of failing.
@Suite("Homebrew locks")
struct LockRetryTests {
    let fakeTool = "/usr/bin/true"

    /// The messages as Homebrew 7 prints them.
    static let vendorInstallLock = "Error: Another `brew vendor-install ruby` process is already running.\nPlease wait for it to finish or terminate it to continue.\n"
    static let formulaLock = "Error: A `brew upgrade jq` process has already locked /opt/homebrew/Cellar/jq.\nPlease wait for it to finish or terminate it to continue.\n"

    @Test("Homebrew's lock errors are recognized, other failures aren't")
    func recognizesLockErrors() {
        #expect(HomebrewLock.isLockError(Self.vendorInstallLock))
        #expect(HomebrewLock.isLockError("Error: Another `brew update` process is already running."))
        #expect(HomebrewLock.isLockError(Self.formulaLock))
        #expect(HomebrewLock.isLockError("Error: A `brew` process has already locked /opt/homebrew/var/homebrew/locks/x.\nGave up after waiting 180 seconds. Terminate it to continue."))
        #expect(HomebrewLock.isLockError("Cannot lock formula.jws.json for download!"))
        #expect(!HomebrewLock.isLockError("Error: Download failed on Cask 'firefox' with message: timed out"))
        #expect(!HomebrewLock.isLockError("==> Quitting application 'Rectangle' (it is already running)"))
    }

    @Test("Pauses double up to a maximum and stop at the limit")
    func backoff() {
        let wait = LockWait(limit: .seconds(60), firstDelay: .seconds(2), maxDelay: .seconds(20), sleep: { _ in })
        var pauses: [Duration] = []
        var waited = Duration.zero
        while let pause = wait.delay(after: pauses.count, waited: waited) {
            pauses.append(pause)
            waited += pause
        }
        #expect(pauses == [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(20), .seconds(10)])
        #expect(waited == .seconds(60))
    }

    @Test("An operation that hits a lock shows that it waits, then runs again")
    func operationWaitsAndRetries() async throws {
        let pauses = PauseRecorder()
        let executor = FakeExecutor(script: [
            "upgrade --cask firefox": [
                .init(exitCode: 1, output: Self.vendorInstallLock.replacingOccurrences(of: "\n", with: "\r\n")),
                .init(exitCode: 1, output: Self.vendorInstallLock.replacingOccurrences(of: "\n", with: "\r\n")),
                .init(output: Fixtures.brewUpgradeLines.joined(separator: "\r\n") + "\r\n"),
            ],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: pauses.lockWait)
        let recorder = EventRecorder()
        try await brew.upgrade(token: "firefox", kind: .cask, reporter: recorder.reporter)

        #expect(executor.argumentLines == Array(repeating: "upgrade --cask firefox", count: 3))
        #expect(pauses.pauses == [.seconds(2), .seconds(4)])
        #expect(recorder.phases.contains(HomebrewLock.waitingPhase))
        #expect(recorder.outputs.filter { $0.hasPrefix("Another Homebrew process is busy") }.count == 1)
        #expect(recorder.progress.last == 1)
    }

    @Test("A lock that doesn't go away ends in a friendly error after about two minutes")
    func operationGivesUp() async throws {
        let pauses = PauseRecorder()
        let executor = FakeExecutor(script: [
            "upgrade --formula jq": [.init(exitCode: 1, output: Self.formulaLock.replacingOccurrences(of: "\n", with: "\r\n"))],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: pauses.lockWait)
        let error = await #expect(throws: BrewError.self) {
            try await brew.upgrade(token: "jq", kind: .formula, reporter: .discard)
        }
        #expect(error?.errorDescription == "Couldn’t start because another update is still running. Try again in a moment.")
        #expect(pauses.pauses.reduce(.zero, +) == .seconds(120))
    }

    @Test("Other failures aren't retried")
    func otherFailuresFailAtOnce() async {
        let pauses = PauseRecorder()
        let executor = FakeExecutor(script: [
            "upgrade --cask firefox": [.init(exitCode: 1, output: "Error: Download failed on Cask 'firefox': curl: (6) Could not resolve host\r\n")],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: pauses.lockWait)
        await #expect(throws: BrewError.self) {
            try await brew.upgrade(token: "firefox", kind: .cask, reporter: .discard)
        }
        #expect(executor.argumentLines.count == 1)
        #expect(pauses.pauses.isEmpty)
    }

    @Test("Queries wait out a lock too")
    func queriesRetry() async throws {
        let pauses = PauseRecorder()
        let executor = FakeExecutor(script: [
            "outdated --json=v2": [
                .init(exitCode: 1, stderr: Self.vendorInstallLock),
                .init(output: Fixtures.brewOutdatedGreedyJSON),
            ],
            "info --json=v2 --installed --cask": [.init(output: Fixtures.brewInfoInstalledJSON)],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: pauses.lockWait,
                                   readApp: { _ in nil })
        let updates = try await brew.outdatedPackages(includeSelfUpdating: false)
        #expect(!updates.isEmpty)
        #expect(executor.argumentLines.filter { $0 == "outdated --json=v2" }.count == 2)
        #expect(pauses.pauses == [.seconds(2)])
    }

    @Test("In a batch, only the package that hit the lock runs again")
    func batchRetriesLockedPackages() async throws {
        let pauses = PauseRecorder()
        let first = "==> Upgrading jq\r\nError: jq: A `brew upgrade jq` process has already locked /opt/homebrew/Cellar/jq.\r\n"
            + "==> Upgrading wget\r\n🍺  /opt/homebrew/Cellar/wget/1.25.0: 92 files, 4.6MB\r\n"
        let outdated = #"{"formulae": [{"name": "jq", "installed_versions": ["1.7.1"], "current_version": "1.8.1"}], "casks": []}"#
        let executor = FakeExecutor(script: [
            "upgrade --formula jq wget": [.init(exitCode: 1, output: first)],
            "outdated --json=v2 --formula jq wget": [.init(exitCode: 1, output: outdated)],
            "upgrade --formula jq": [.init(output: "==> Upgrading jq\r\n")],
            "outdated --json=v2 --formula jq": [.init(output: #"{"formulae": [], "casks": []}"#)],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: pauses.lockWait)
        let jq = EventRecorder(), wget = EventRecorder()
        let outcomes = await brew.upgrade([UpgradeItem(token: "jq", kind: .formula, reporter: jq.reporter),
                                           UpgradeItem(token: "wget", kind: .formula, reporter: wget.reporter)],
                                          control: UpgradeControl())
        #expect(outcomes["jq"]?.isSucceeded == true)
        #expect(outcomes["wget"]?.isSucceeded == true)
        #expect(executor.argumentLines.filter { $0.hasPrefix("upgrade") } == ["upgrade --formula jq wget", "upgrade --formula jq"])
        #expect(jq.phases.contains(HomebrewLock.waitingPhase))
        #expect(!wget.phases.contains(HomebrewLock.waitingPhase))
        // The first pause, taken in steps of at most a second so a cancel ends it early.
        #expect(pauses.pauses.reduce(.zero, +) == .seconds(2))
    }

    @Test("Portable Ruby is set up on its own after installing and updating Homebrew")
    func setsUpRubyFirst() async throws {
        let executor = FakeExecutor(script: [
            "--version": [.init(output: "Homebrew 7.0.14\n")],
            "setup-ruby": [.init()],
            "update": [.init(output: "Already up-to-date.\r\n")],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        try await brew.installManager(reporter: .discard)
        #expect(executor.argumentLines == ["--version", "setup-ruby"])
        try await brew.updateManager(reporter: .discard)
        #expect(executor.argumentLines.suffix(2) == ["update", "setup-ruby"])
    }

    @Test("Homebrew waiting for another download shows as waiting")
    func waitingForADownloadIsAPhase() {
        var parser = BrewOutputParser(tool: .homebrew, activity: .upgrade)
        let events = parser.consume(lines: ["Warning: Waiting for another Homebrew process to finish downloading /Users/me/Library/Caches/Homebrew/api/formula.jws.json..."])
        #expect(events.phases == [HomebrewLock.waitingPhase])
    }
}
