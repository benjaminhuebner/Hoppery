//
//  TestSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Synchronization

/// Splits raw terminal bytes the way `TerminalProcess` does.
func terminalLines(_ raw: String, chunkSize: Int? = nil) -> [ProcessLine] {
    var splitter = TerminalLineSplitter()
    let bytes = Array(raw.utf8)
    var lines: [ProcessLine] = []
    if let chunkSize {
        var index = 0
        while index < bytes.count {
            let end = min(index + chunkSize, bytes.count)
            lines += splitter.feed(bytes[index..<end])
            index = end
        }
    } else {
        lines += splitter.feed(bytes)
    }
    return lines + splitter.flush()
}

extension BrewOutputParser {
    /// Feeds lines as standard output, one at a time.
    mutating func consume(lines: [String]) -> [Event] {
        lines.flatMap { consume(ProcessLine(text: $0, stream: .stdout)) }
    }
}

/// Feeds raw terminal output through splitter and parser and returns all events, including `finish()`'s.
func parse(_ raw: String, into parser: inout BrewOutputParser) -> [BrewOutputParser.Event] {
    terminalLines(raw).flatMap { parser.consume($0) } + parser.finish()
}

extension [BrewOutputParser.Event] {
    var progressValues: [Double] {
        compactMap { if case .progress(let value) = $0 { return value } else { return nil } }
    }

    var phases: [String] {
        compactMap { if case .phase(let text) = $0 { return text } else { return nil } }
    }

    var logs: [String] {
        compactMap { if case .log(let text, _) = $0 { return text } else { return nil } }
    }
}

extension Array where Element == Double {
    var isNonDecreasing: Bool { zip(self, dropFirst()).allSatisfy { $0 <= $1 } }
}

/// Collects reporter events.
final class EventRecorder: Sendable {
    private let storage = Mutex<[OperationEvent]>([])

    var reporter: OperationReporter { OperationReporter { [self] event in storage.withLock { $0.append(event) } } }
    var events: [OperationEvent] { storage.withLock { $0 } }

    var commands: [String] {
        events.compactMap { if case .command(let text) = $0 { return text } else { return nil } }
    }
    /// Output lines, whether the operation records them in the console (`.output`) or only echoes them (`.echo`).
    var outputs: [String] {
        events.compactMap { event in
            switch event {
            case .output(let text, _), .echo(let text, _): text
            default: nil
            }
        }
    }
    var progress: [Double] {
        events.compactMap { if case .progress(let value) = $0 { return value } else { return nil } }
    }
    var phases: [String] {
        events.compactMap { if case .phase(let text) = $0 { return text } else { return nil } }
    }
}

/// Replays canned output for commands, keyed by their arguments joined by spaces (e.g. "install --cask rectangle").
/// With a script, each run of a command takes its next reply and the last one repeats.
final class FakeExecutor: CommandExecuting {
    private let script: Mutex<[String: [Reply]]>
    private let recorded = Mutex<[ShellCommand]>([])
    private let cancelled = Mutex(false)
    /// Yields the arguments of a streamed command once it holds.
    let holding = AsyncStream<String>.makeStream()

    convenience init(_ replies: [String: Reply]) { self.init(script: replies.mapValues { [$0] }) }
    init(script: [String: [Reply]]) { self.script = Mutex(script) }

    var commands: [ShellCommand] { recorded.withLock { $0 } }
    var argumentLines: [String] { commands.map { $0.arguments.joined(separator: " ") } }
    /// A holding command saw its task cancelled (a real process would have been interrupted).
    var sawCancel: Bool { cancelled.withLock { $0 } }

    func stream(_ command: ShellCommand,
                onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> ProcessResult {
        let reply = reply(for: command)
        terminalLines(reply.output).forEach(onLine)
        reply.stderr.split(whereSeparator: \.isNewline).forEach {
            onLine(ProcessLine(text: String($0), stream: .stderr))
        }
        if let hold = reply.hold {
            holding.continuation.yield(command.arguments.joined(separator: " "))
            do {
                try await Task.sleep(for: hold)
            } catch {
                cancelled.withLock { $0 = true }
                throw CancellationError()
            }
        }
        return ProcessResult(exitCode: reply.exitCode, stdout: reply.output, stderr: reply.stderr)
    }
}

/// Wraps an executor and cancels an attached task once the command with the given arguments has finished,
/// e.g. to simulate the user tapping Cancel right after `zb uninstall jq` returned.
final class CancellingExecutor: CommandExecuting {
    private let base: any CommandExecuting
    private let trigger: String
    private let task = Mutex<Task<Void, Error>?>(nil)

    init(_ base: any CommandExecuting, cancelAfter arguments: String) {
        self.base = base
        self.trigger = arguments
    }

    func attach(_ task: Task<Void, Error>) { self.task.withLock { $0 = task } }

    private func finished(_ command: ShellCommand) {
        guard command.arguments.joined(separator: " ") == trigger else { return }
        task.withLock { $0 }?.cancel()
    }

    func run(_ command: ShellCommand, timeout: Duration?) async throws -> ProcessResult {
        let result = try await base.run(command, timeout: timeout)
        finished(command)
        return result
    }

    func stream(_ command: ShellCommand,
                onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> ProcessResult {
        let result = try await base.stream(command, onLine: onLine)
        finished(command)
        return result
    }
}

/// A temporary directory, removed on deinit.
final class TemporaryDirectory: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "brewengine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}
