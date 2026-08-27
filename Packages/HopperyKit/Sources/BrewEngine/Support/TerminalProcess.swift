//
//  TerminalProcess.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.08.26.
//

import BrewCore
import Darwin
import Foundation
import Synchronization

/// Runs a command attached to a pseudo-terminal (200×50) so Homebrew and zerobrew draw live progress bars.
///
/// Besides giving the child a terminal:
/// - Lines also end at cursor-movement escapes (`ESC[nG`, `ESC[nF`, `ESC[nA`). Homebrew redraws its download
///   frames with `ESC[K ESC[0G` and never prints `\r`, so a plain `\n`/`\r` splitter would see one giant line
///   only when the download finishes.
/// - stdin is `/dev/null` and the child gets no controlling terminal, so nothing can block on a prompt
///   (`sudo` without askpass fails fast, zerobrew's "Initialize now? [Y/n]" is skipped).
/// - Only the last 512 KB of output are kept for the returned `ProcessResult`.
enum TerminalProcess {
    static let columns: UInt16 = 200
    static let rows: UInt16 = 50

    /// Runs `command` and delivers its output lines as they arrive (serially, on a background thread).
    static func run(
        _ command: ShellCommand,
        onLine: @escaping @Sendable (ProcessLine) -> Void
    ) async throws -> ProcessResult {
        let session = TerminalSession(command: command, onLine: onLine)
        let journal = CommandJournal.begin(command)
        do {
            let result = try await withTaskCancellationHandler {
                try await session.start()
            } onCancel: {
                session.cancel()
            }
            journal.end(result, outputWasStreamed: true)
            return result
        } catch {
            journal.end(failing: error)
            throw error
        }
    }
}
