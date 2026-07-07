//
//  ProcessRunner.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.07.26.
//

import Foundation
import Synchronization

/// Runs child processes on pipes and collects their output. Commands that want a pseudo-terminal
/// (`ShellCommand.usePTY`) go through BrewEngine's `TerminalProcess` instead.
public enum ProcessRunner {
    /// Runs a command, calling `onLine` for every output line as it arrives (on a background thread).
    /// The returned result still contains the full collected output.
    public static func stream(
        _ command: ShellCommand,
        timeout: Duration? = nil,
        onLine: (@Sendable (ProcessLine) -> Void)?
    ) async throws -> ProcessResult {
        let runner = RunningProcess(command: command, onLine: onLine)
        // Every command shows in the expert console the moment it starts, and how it ended.
        let journal = CommandJournal.begin(command)
        do {
            let result = try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: ProcessResult?.self) { group in
                    group.addTask { try await runner.start() }
                    if let timeout {
                        group.addTask {
                            try await Task.sleep(for: timeout)
                            runner.terminate(timedOut: true)
                            return nil
                        }
                    }
                    defer { group.cancelAll() }
                    while let next = try await group.next() {
                        if let result = next { return result }
                    }
                    throw BrewError.timedOut(command.shortDisplayString)
                }
            } onCancel: {
                runner.terminate()
            }
            journal.end(result, outputWasStreamed: onLine != nil)
            return result
        } catch {
            journal.end(failing: error)
            throw error
        }
    }
}

/// Splits a byte stream into lines on `\n` and `\r`, stripping ANSI escape sequences.
struct LineSplitter {
    private var pending = Data()

    mutating func feed(_ data: Data, stream: ProcessLine.Stream) -> [ProcessLine] {
        pending.append(data)
        var lines: [ProcessLine] = []
        var start = pending.startIndex
        var i = pending.startIndex
        while i < pending.endIndex {
            let byte = pending[i]
            if byte == 0x0A || byte == 0x0D {
                let isRedraw = byte == 0x0D && (i + 1 >= pending.endIndex || pending[i + 1] != 0x0A)
                let text = ANSI.strip(String(decoding: pending[start..<i], as: UTF8.self))
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    lines.append(ProcessLine(text: text, stream: stream, isRedraw: isRedraw))
                }
                // Treat "\r\n" as a single newline.
                if byte == 0x0D, i + 1 < pending.endIndex, pending[i + 1] == 0x0A { i += 1 }
                start = i + 1
            }
            i += 1
        }
        pending = Data(pending[start...])
        return lines
    }

    mutating func flush(stream: ProcessLine.Stream) -> [ProcessLine] {
        defer { pending = Data() }
        let text = ANSI.strip(String(decoding: pending, as: UTF8.self))
        return text.trimmingCharacters(in: .whitespaces).isEmpty ? [] : [ProcessLine(text: text, stream: stream)]
    }
}
