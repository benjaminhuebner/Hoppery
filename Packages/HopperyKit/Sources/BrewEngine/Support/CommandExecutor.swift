//
//  CommandExecutor.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.08.26.
//

import BrewCore
import Foundation
import Synchronization

/// Runs commands for the backends. Abstracted so tests can replay recorded transcripts.
protocol CommandExecuting: Sendable {
    /// Runs a command and collects its output. A non-zero exit is not an error.
    /// Throws `BrewError.timedOut` when `timeout` elapses, `CancellationError` when the task is cancelled.
    func run(_ command: ShellCommand, timeout: Duration?) async throws -> ProcessResult

    /// Runs a command and delivers output lines as they arrive (serially, on a background thread).
    func stream(
        _ command: ShellCommand,
        onLine: @escaping @Sendable (ProcessLine) -> Void
    ) async throws -> ProcessResult
}

/// Collected output always comes through pipes (`ProcessRunner`). Streamed commands that ask for a pseudo-terminal
/// go through `TerminalProcess`, which also understands cursor-movement redraws (Homebrew's download bars use
/// `ESC[0G` instead of `\r`).
struct LiveCommandExecutor: CommandExecuting {
    func run(_ command: ShellCommand, timeout: Duration?) async throws -> ProcessResult {
        try await Self.withTimeout(timeout, label: command.shortDisplayString) {
            try await ProcessRunner.run(command)
        }
    }

    func stream(
        _ command: ShellCommand,
        onLine: @escaping @Sendable (ProcessLine) -> Void
    ) async throws -> ProcessResult {
        if command.usePTY {
            return try await TerminalProcess.run(command, onLine: onLine)
        }
        return try await ProcessRunner.stream(command, onLine: onLine)
    }

    /// Runs `work`, cancelling it after `timeout` and reporting that as `BrewError.timedOut`
    /// (instead of the `CancellationError` the cancelled process would surface).
    static func withTimeout<T: Sendable>(
        _ timeout: Duration?,
        label: String,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        guard let timeout else { return try await work() }
        let fired = Flag()
        do {
            return try await withThrowingTaskGroup(of: T?.self) { group in
                group.addTask { try await work() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    fired.set()
                    return nil
                }
                defer { group.cancelAll() }
                while let next = try await group.next() {
                    if let value = next { return value }
                    group.cancelAll()
                }
                throw BrewError.timedOut(label)
            }
        } catch {
            if fired.isSet { throw BrewError.timedOut(label) }
            throw error
        }
    }
}

/// A thread-safe one-way boolean.
final class Flag: Sendable {
    private let value = Mutex(false)
    func set() { value.withLock { $0 = true } }
    var isSet: Bool { value.withLock { $0 } }
}

extension OperationReporter {
    func apply(_ events: [BrewOutputParser.Event]) {
        for event in events {
            switch event {
            case .log(let text, let stream): output(text, stream: stream)
            case .phase(let text): phase(text)
            case .progress(let value): progress(value)
            }
        }
    }
}
