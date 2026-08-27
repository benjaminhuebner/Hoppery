//
//  StreamedCommand.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.08.26.
//

import BrewCore
import Foundation
import Synchronization

/// Runs a command while feeding its output through a `BrewOutputParser` into an `OperationReporter`.
enum StreamedCommand {
    struct Outcome: Sendable {
        let result: ProcessResult
        let parser: BrewOutputParser
    }

    static let finishingNotice = "It can’t stop safely at this point, so it finishes first."

    /// Cancelling the calling task stops the command only until it is past its point of no return
    /// (`BrewOutputParser.isCommitted`): an interrupted app move, bottle pour or keg link can't be rolled back.
    /// After that the command finishes and its real outcome is reported, even if the task was cancelled.
    ///
    /// - Parameter throwOnFailure: when true, a non-zero exit throws the parser's mapped `BrewError`.
    @discardableResult
    static func run(
        _ command: ShellCommand,
        executor: any CommandExecuting,
        parser: BrewOutputParser,
        token: String?,
        reporter: OperationReporter,
        throwOnFailure: Bool = true
    ) async throws -> Outcome {
        try Task.checkCancellation()  // nothing has started yet, so stopping is always safe here
        reporter.command(command.shortDisplayString)
        let state = ParserState(parser)
        // The command runs in its own task so the caller's cancellation can be held back once it is committed.
        let process = Task {
            try await executor.stream(command) { line in
                state.consume(line, reporter: reporter)
            }
        }
        let result: ProcessResult
        do {
            result = try await withTaskCancellationHandler {
                try await process.value
            } onCancel: {
                if state.isCommitted {
                    reporter.info(finishingNotice)
                } else {
                    process.cancel()
                }
            }
        } catch {
            state.finish(reporter: reporter)
            throw error
        }
        state.finish(reporter: reporter)
        // Once committed, the command's real exit is the outcome.
        if !state.isCommitted { try Task.checkCancellation() }

        let final = state.snapshot
        if throwOnFailure, !result.succeeded {
            throw final.failure(exitCode: result.exitCode, command: command.shortDisplayString, token: token)
        }
        return Outcome(result: result, parser: final)
    }
}

/// Serializes parser access: pipe output arrives on two threads (stdout and stderr).
/// Events are handed to the reporter inside the lock so their order is preserved.
private final class ParserState: Sendable {
    private let parser: Mutex<BrewOutputParser>
    /// Kept outside the parser lock so a cancellation handler never waits for it.
    private let committed = Flag()

    init(_ parser: BrewOutputParser) {
        self.parser = Mutex(parser)
        if parser.isCommitted { committed.set() }
    }

    func consume(_ line: ProcessLine, reporter: OperationReporter) {
        let isCommitted = parser.withLock { parser -> Bool in
            reporter.apply(parser.consume(line))
            return parser.isCommitted
        }
        if isCommitted { committed.set() }
    }

    func finish(reporter: OperationReporter) {
        parser.withLock { reporter.apply($0.finish()) }
    }

    /// The command is past its point of no return (see `BrewOutputParser.isCommitted`).
    var isCommitted: Bool { committed.isSet }

    var snapshot: BrewOutputParser { parser.withLock { $0 } }
}
