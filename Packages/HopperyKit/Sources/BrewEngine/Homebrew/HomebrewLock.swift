//
//  HomebrewLock.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.08.26.
//

import BrewCore
import Foundation

/// Homebrew's "another Homebrew process is busy" errors (the `brew update` shell lock, formula keg locks, the API
/// download lock), where it refuses instead of waiting. Each stops the command before it changed anything, so running
/// it again once the other process is done is safe.
enum HomebrewLock {
    /// The phase shown while waiting for another Homebrew process. Without an ellipsis, like every phase: the views
    /// add one.
    static let waitingPhase = String(localized: "Waiting for another update", bundle: #bundle)

    /// Whether `text` (one line or a whole output) contains one of the errors above.
    static func isLockError(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("process is already running"), lower.contains("brew") { return true }
        if lower.contains("process has already locked") { return true }
        return lower.contains("cannot lock") && lower.contains("for download")
    }

    static func isLockError(lines: [String]) -> Bool {
        lines.contains(where: isLockError)
    }
}

/// How long Hoppery waits for another Homebrew process before it reports the lock error: pauses that double from
/// `firstDelay` up to `maxDelay`, for at most `limit` in all.
struct LockWait: Sendable {
    var limit: Duration
    var firstDelay: Duration
    var maxDelay: Duration
    /// Waits; throws when the waiting task is cancelled. Tests pass one that returns at once.
    var sleep: @Sendable (Duration) async throws -> Void

    /// About two minutes: longer than a `brew update` or a Portable Ruby download usually takes, short enough that
    /// a Homebrew process that hangs doesn't hold an update for long.
    static let standard = LockWait(limit: .seconds(120), firstDelay: .seconds(2), maxDelay: .seconds(20),
                                   sleep: { try await Task.sleep(for: $0) })

    /// The pause before the next attempt after `attempt` failed ones, or nil once `waited` reached `limit`.
    func delay(after attempt: Int, waited: Duration) -> Duration? {
        guard waited < limit else { return nil }
        var delay = firstDelay
        for _ in 0..<max(attempt, 0) { delay = min(delay * 2, maxDelay) }
        return min(delay, limit - waited)
    }
}

extension HomebrewBackend {
    /// Runs a query (collected output), waiting out Homebrew's lock errors (`HomebrewLock`) for up to
    /// `lockWait.limit`. Any other result, failed or not, is returned as it is.
    func runQuery(_ command: ShellCommand, timeout: Duration = HomebrewBackend.queryTimeout) async throws -> ProcessResult {
        try await retryingOnLockError(reporter: nil) {
            try await executor.run(command, timeout: timeout)
        }
    }

    /// Like `runQuery`, but streams the output to `reporter` and shows that it waits.
    func runCollectingWaitingForLock(_ command: ShellCommand, reporter: OperationReporter) async throws -> ProcessResult {
        try await retryingOnLockError(reporter: reporter) {
            try await executor.stream(command) { line in
                reporter.output(line.text, stream: line.stream == .stderr ? .stderr : .stdout)
            }
        }
    }

    private func retryingOnLockError(reporter: OperationReporter?,
                                     _ run: () async throws -> ProcessResult) async throws -> ProcessResult {
        var attempt = 0
        var waited = Duration.zero
        while true {
            let result = try await run()
            guard !result.succeeded, HomebrewLock.isLockError(result.stderr + "\n" + result.stdout),
                  let delay = lockWait.delay(after: attempt, waited: waited) else { return result }
            if let reporter { Self.reportWaiting(reporter, firstTime: attempt == 0) }
            try await lockWait.sleep(delay)
            waited += delay
            attempt += 1
        }
    }

    /// Runs a streamed command, again after a pause while Homebrew refuses with a lock error, up to `lockWait.limit`.
    /// - Parameter repairsOnFailure: after an unrecognized failure, run `repairAfterFailure` and retry once if it
    ///   repaired something.
    @discardableResult
    func runWaitingForLock(
        _ command: ShellCommand,
        parser makeParser: () -> BrewOutputParser,
        token: String?,
        reporter: OperationReporter,
        repairsOnFailure: Bool = false
    ) async throws -> StreamedCommand.Outcome {
        var attempt = 0
        var waited = Duration.zero
        var repaired = false
        while true {
            let outcome = try await StreamedCommand.run(command, executor: executor, parser: makeParser(),
                                                        token: token, reporter: reporter, throwOnFailure: false)
            if outcome.result.succeeded { return outcome }
            guard HomebrewLock.isLockError(lines: outcome.parser.errorLines),
                  let delay = lockWait.delay(after: attempt, waited: waited) else {
                if repairsOnFailure, !repaired, !Task.isCancelled,
                   BrewOutputParser.needsHealthCheck(errorLines: outcome.parser.errorLines,
                                                     otherLines: outcome.parser.recentLines, tool: .homebrew),
                   await repairAfterFailure(reporter: reporter) {
                    repaired = true
                    reporter.info(String(localized: "Hoppery repaired Homebrew and tries again.", bundle: #bundle))
                    continue
                }
                throw outcome.parser.failure(exitCode: outcome.result.exitCode, command: command.shortDisplayString,
                                             token: token)
            }
            Self.reportWaiting(reporter, firstTime: attempt == 0)
            try await lockWait.sleep(delay)
            waited += delay
            attempt += 1
        }
    }

    static func reportWaiting(_ reporter: OperationReporter, firstTime: Bool) {
        reporter.phase(HomebrewLock.waitingPhase)
        if firstTime {
            reporter.info(String(localized: "Another Homebrew process is busy. Hoppery waits for it to finish and tries again.", bundle: #bundle))
        }
    }
}
