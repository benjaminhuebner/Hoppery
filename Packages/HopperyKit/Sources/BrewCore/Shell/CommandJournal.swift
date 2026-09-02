//
//  CommandJournal.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.09.26.
//

import Foundation
import Observation
import Synchronization

/// One line of the console in expert mode.
public struct ConsoleEntry: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// A command line, exactly as it was started.
        case command
        /// A line the command printed.
        case output
        /// A line the command printed to standard error.
        case error
        /// How a command ended: exit status and how long it took.
        case status
        /// A note from Hoppery itself (not printed by a tool).
        case note
    }

    public let id: Int
    public let kind: Kind
    public let text: String

    public init(id: Int, kind: Kind, text: String) {
        self.id = id; self.kind = kind; self.text = text
    }
}

/// Everything Hoppery runs outside its own process, for the console in expert mode: each command line the moment
/// it starts (`brew`, `zb`, system tools, whatever goes through `ProcessRunner` or a pseudo-terminal), the output
/// of installs, updates and removals, and how each command ended.
///
/// Commands report from any thread through the static functions; entries are applied on the main actor in batches,
/// so chatty output doesn't flood SwiftUI. The journal keeps the last `maxEntries` lines.
///
/// ```swift
/// let token = CommandJournal.begin(command)          // "$ /opt/homebrew/bin/brew outdated --json=v2"
/// let result = try await run(command)
/// token.end(exitCode: result.exitCode, hiddenOutputBytes: result.stdout.utf8.count)
/// ```
@MainActor
@Observable
public final class CommandJournal {
    public static let shared = CommandJournal()
    private static let maxEntries = 4000

    public private(set) var entries: [ConsoleEntry] = []
    /// Command lines running right now, oldest first.
    public private(set) var running: [String] = []

    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var runningByToken: [Int: String] = [:]
    @ObservationIgnored private var runningOrder: [Int] = []
    /// The entry id of each running command's line, to tell whether its status line follows it directly.
    @ObservationIgnored private var commandEntry: [Int: Int] = [:]

    nonisolated private static let buffer = CoalescingBuffer<JournalEvent>()
    nonisolated private static let lastToken = Mutex(0)

    /// Plain text of the whole journal, commands prefixed with `$`.
    public var transcript: String {
        entries.map { $0.kind == .command ? "$ \($0.text)" : $0.text }.joined(separator: "\n")
    }

    public func clear() {
        entries.removeAll()
    }

    /// "brew info --json=v2 --installed" for "/opt/homebrew/bin/brew info --json=v2 --installed", cut at 48 characters.
    public static func shortName(_ commandLine: String) -> String {
        var words = commandLine.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if let first = words.first { words[0] = (first as NSString).lastPathComponent }
        let short = words.joined(separator: " ")
        return short.count > 48 ? short.prefix(47) + "…" : short
    }

    // MARK: Recording (any thread)

    /// A started command. Call `end` once when it exits or fails to start.
    public struct Token: Sendable {
        let id: Int
        let started: ContinuousClock.Instant

        /// - Parameters:
        ///   - exitCode: the exit status, or nil when the command never ran or was stopped.
        ///   - failure: why it didn't finish normally ("cancelled", "timed out", a launch error).
        ///   - hiddenOutputBytes: size of output Hoppery read itself instead of showing it (JSON from a query).
        public func end(exitCode: Int32?, failure: String? = nil, hiddenOutputBytes: Int = 0) {
            let seconds = (ContinuousClock.now - started) / .seconds(1)
            var parts: [String] = []
            if let failure { parts.append(failure) } else if let exitCode { parts.append("exit \(exitCode)") }
            parts.append(Self.duration(seconds))
            if hiddenOutputBytes > 0 {
                parts.append("\(ByteCountFormatter.string(fromByteCount: Int64(hiddenOutputBytes), countStyle: .file)) of output read by Hoppery")
            }
            CommandJournal.push(.end(token: id, text: parts.joined(separator: " · ")))
        }

        private static func duration(_ seconds: Double) -> String {
            seconds < 10 ? String(format: "%.1f s", seconds) : "\(Int(seconds.rounded())) s"
        }
    }

    /// Records that `command` starts now.
    nonisolated public static func begin(_ command: ShellCommand) -> Token {
        begin(commandLine: command.displayString)
    }

    /// Records a command that isn't a `ShellCommand` (a simulated one, for example).
    nonisolated public static func begin(commandLine: String) -> Token {
        let id = lastToken.withLock { last in
            last += 1
            return last
        }
        let token = Token(id: id, started: .now)
        push(.start(token: token.id, text: commandLine))
        return token
    }

    /// Records a line a running command printed.
    nonisolated public static func output(_ text: String, isError: Bool = false) {
        push(.line(kind: isError ? .error : .output, text: text))
    }

    /// Records a note from Hoppery itself.
    nonisolated public static func note(_ text: String) {
        push(.line(kind: .note, text: text))
    }

    nonisolated private static func push(_ event: JournalEvent) {
        if buffer.append(event) {
            Task { @MainActor in shared.drain() }
        }
    }

    // MARK: Applying (main actor)

    /// Applies everything recorded so far. Tests call it to read the journal without waiting for the main actor.
    public func drain() {
        let events = Self.buffer.takeAll()
        guard !events.isEmpty else { return }
        var added: [ConsoleEntry] = []
        added.reserveCapacity(events.count)
        func add(_ kind: ConsoleEntry.Kind, _ text: String) {
            nextID += 1
            added.append(ConsoleEntry(id: nextID, kind: kind, text: text))
        }
        for event in events {
            switch event {
            case .start(let token, let text):
                add(.command, text)
                commandEntry[token] = nextID
                runningByToken[token] = text
                runningOrder.append(token)
            case .line(let kind, let text):
                add(kind, text)
            case .end(let token, let text):
                // Commands run side by side: when other lines came in between, the status says whose it is.
                if let command = runningByToken[token], commandEntry[token] != nextID {
                    add(.status, "\(Self.shortName(command)): \(text)")
                } else {
                    add(.status, text)
                }
                commandEntry[token] = nil
                runningByToken[token] = nil
                runningOrder.removeAll { $0 == token }
            }
        }
        entries.append(contentsOf: added)
        if entries.count > Self.maxEntries {
            // In chunks: the console rewrites its whole text when lines leave the front.
            entries.removeFirst(entries.count - Self.maxEntries + 500)
        }
        let nowRunning = runningOrder.compactMap { runningByToken[$0] }
        if nowRunning != running { running = nowRunning }
    }
}

private enum JournalEvent: Sendable {
    case start(token: Int, text: String)
    case line(kind: ConsoleEntry.Kind, text: String)
    case end(token: Int, text: String)
}

extension CommandJournal.Token {
    /// Ends the record with the command's exit status. Output nobody streamed was read by Hoppery itself (JSON
    /// from a query, for example); the console says how much instead of printing it.
    public func end(_ result: ProcessResult, outputWasStreamed: Bool) {
        end(exitCode: result.exitCode,
            hiddenOutputBytes: outputWasStreamed ? 0 : result.stdout.utf8.count + result.stderr.utf8.count)
    }

    /// Ends the record for a command that threw instead of exiting. The console is expert mode's, so it keeps the
    /// technical detail (the command and why it stopped).
    public func end(failing error: Error) {
        let failure = error is CancellationError
            ? "cancelled" : (error as? BrewError)?.technicalDescription ?? error.brewMessage
        end(exitCode: nil, failure: failure)
    }
}
