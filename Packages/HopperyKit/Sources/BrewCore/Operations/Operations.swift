//
//  Operations.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.08.26.
//

import Foundation
import Observation

public enum OperationKind: String, Codable, Sendable, Hashable {
    case install
    case update
    case uninstall
    /// Updating a package manager itself (brew update, zerobrew self-update).
    case maintenance
    /// Installing a package manager (onboarding).
    case bootstrap

    public var verb: String {
        switch self {
        case .install, .bootstrap: String(localized: "Installing", bundle: #bundle, comment: "Status of an app.")
        case .update, .maintenance: String(localized: "Updating", bundle: #bundle, comment: "Status of an app.")
        case .uninstall: String(localized: "Removing", bundle: #bundle, comment: "Status of an app.")
        }
    }
}

public enum OperationState: Equatable, Sendable {
    case queued
    case running
    case succeeded
    case failed(String)
    case cancelled

    public var isFinished: Bool {
        switch self {
        case .succeeded, .failed, .cancelled: true
        case .queued, .running: false
        }
    }
}

/// One line of console output.
public struct LogLine: Identifiable, Hashable, Sendable {
    public enum Stream: String, Sendable { case stdout, stderr, command, info }
    public let id: Int
    public let stream: Stream
    public let text: String

    public init(id: Int, stream: Stream, text: String) {
        self.id = id; self.stream = stream; self.text = text
    }
}

/// Events emitted by backends while they work. Delivered in order to the owning `BrewOperation`.
public enum OperationEvent: Sendable {
    /// The exact command line about to run (shown in expert mode).
    case command(String)
    /// A line of output.
    case output(String, LogLine.Stream)
    /// A line of output the command's runner already recorded in the console itself, because several operations
    /// share the command (one `brew upgrade` for several apps): logged here, not recorded a second time.
    case echo(String, LogLine.Stream)
    /// Progress 0...1. An operation keeps the highest value reported.
    case progress(Double)
    /// Short human-readable phase, e.g. "Downloading", "Installing", "Verifying".
    case phase(String)
}

/// Sendable handle that backends use to report progress and output. Cheap to copy.
public struct OperationReporter: Sendable {
    private let sink: @Sendable (OperationEvent) -> Void

    public init(_ sink: @escaping @Sendable (OperationEvent) -> Void) { self.sink = sink }

    public func command(_ commandLine: String) { sink(.command(commandLine)) }
    public func output(_ line: String, stream: LogLine.Stream = .stdout) { sink(.output(line, stream)) }
    public func info(_ line: String) { sink(.output(line, .info)) }
    /// A line the caller recorded in the console itself (`OperationEvent.echo`).
    public func echo(_ line: String, stream: LogLine.Stream = .stdout) { sink(.echo(line, stream)) }
    public func progress(_ fraction: Double) { sink(.progress(min(max(fraction, 0), 1))) }
    public func phase(_ text: String) { sink(.phase(text)) }

    /// A reporter that drops everything.
    public static let discard = OperationReporter { _ in }
}

/// A queued or running piece of work (install, update, uninstall, maintenance).
/// Observable on the main actor; backends talk to it only through `OperationReporter`.
@MainActor
@Observable
public final class BrewOperation: Identifiable {
    public let id = UUID()
    public let kind: OperationKind
    public let title: String
    public let appID: AppID?
    public let sourceID: SourceID?
    public let createdAt = Date.now

    public private(set) var state: OperationState = .queued
    public private(set) var progress: Double?
    public private(set) var phase: String = StatusText.waiting
    /// The phase a backend reported, or nil while the operation only has its own placeholder ("Waiting", then
    /// "Starting"): callers then name the kind of work instead (`kind.verb`).
    public var reportedPhase: String? {
        phase.isEmpty || phase == StatusText.starting || phase == StatusText.waiting ? nil : phase
    }
    public private(set) var log: [LogLine] = []
    public private(set) var startedAt: Date?
    /// The work finished successfully and Hoppery is refreshing state before marking it done.
    public internal(set) var isFinalizing = false
    public private(set) var finishedAt: Date?

    @ObservationIgnored private var lineCounter = 0
    private let buffer = CoalescingBuffer<OperationEvent>()
    @ObservationIgnored var workTask: Task<Void, Never>?
    /// Called once when the operation reaches a final state (the model keeps its active lists with it).
    @ObservationIgnored var onFinish: (@MainActor (BrewOperation) -> Void)?
    /// Replaces cancelling `workTask` when the task is shared: an update that runs in one `brew upgrade` with
    /// others asks its batch to drop it instead (`UpdateBatch.cancel(_:)`).
    @ObservationIgnored var cancelHandler: (@MainActor (BrewOperation) -> Void)?
    /// The Homebrew update batch this update belongs to, if any.
    @ObservationIgnored var updateBatch: UpdateBatch?
    /// Finished before the command that did the work ended (an update in a batch, done while the others go on):
    /// that command's later lines for it, such as caveats, still go into the log.
    @ObservationIgnored var logsAfterFinishing = false
    private static let maxLogLines = 4000

    init(kind: OperationKind, title: String, appID: AppID? = nil, sourceID: SourceID? = nil) {
        self.kind = kind
        self.title = title
        self.appID = appID
        self.sourceID = sourceID
    }

    /// Creates the reporter backends use. Events from any thread are buffered and applied
    /// in order on the main actor (batched, so chatty output doesn't flood SwiftUI).
    func makeReporter() -> OperationReporter {
        let buffer = self.buffer
        return OperationReporter { [weak self] event in
            if buffer.append(event) {
                Task { @MainActor in self?.drain() }
            }
        }
    }

    /// Applies all buffered events now.
    func drain() {
        for event in buffer.takeAll() { apply(event) }
    }

    public var isFinished: Bool { state.isFinished }
    public var isRunning: Bool { state == .running }

    public var failureMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    /// Plain-text transcript, e.g. for "Copy Log".
    public var transcript: String {
        log.map { line in
            switch line.stream {
            case .command: "$ \(line.text)"
            default: line.text
            }
        }.joined(separator: "\n")
    }

    public func cancel() {
        // While finalizing, the change is already made and only the state refresh is left: nothing to cancel.
        guard !state.isFinished, !isFinalizing else { return }
        if let cancelHandler {
            cancelHandler(self)
            return
        }
        workTask?.cancel()
        if state == .queued { finish(.cancelled) }
    }

    // MARK: Internal state machine (driven by HopperyModel)

    func markRunning() {
        state = .running
        startedAt = .now
        phase = StatusText.starting
    }

    func finish(_ final: OperationState) {
        guard !state.isFinished else { return }
        drain()
        state = final
        finishedAt = .now
        switch final {
        case .succeeded:
            progress = 1
            phase = String(localized: "Done", bundle: #bundle, comment: "Status of a finished install or update.")
        case .failed(let message):
            phase = StatusText.failed
            append(.info, StatusText.error(message))
        case .cancelled:
            phase = String(localized: "Cancelled", bundle: #bundle, comment: "Status of a stopped install or update.")
        default: break
        }
        let callback = onFinish
        onFinish = nil
        callback?(self)
    }

    func apply(_ event: OperationEvent) {
        if state.isFinished {
            guard logsAfterFinishing else { return }
            switch event {
            case .output(let text, let stream): append(stream, text)
            case .echo(let text, let stream): append(stream, text, recordsInConsole: false)
            case .command, .progress, .phase: break
            }
            return
        }
        switch event {
        case .command(let cmd):
            append(.command, cmd)
        case .output(let text, let stream):
            append(stream, text)
        case .echo(let text, let stream):
            append(stream, text, recordsInConsole: false)
        case .progress(let value):
            // Progress only moves forward: a smaller value keeps what was reached, so a bar never empties and fills
            // again in the middle of an install.
            progress = max(progress ?? 0, value)
        case .phase(let text):
            phase = text
        }
    }

    /// The work made its change: full progress and "Finishing" while the model reads the new state, so a button goes
    /// straight from the progress glass to Open without showing Get in between.
    func beginFinalizing() {
        drain()
        apply(.progress(1))
        apply(.phase(String(localized: "Finishing", bundle: #bundle, comment: "Status of an install or update.")))
        isFinalizing = true
    }

    /// Logs the error's technical description when it says more than the failure message.
    func appendTechnicalDetails(of error: any Error) {
        guard let technical = (error as? BrewError)?.technicalDescription, technical != error.brewMessage else { return }
        append(.info, technical)
    }

    /// Turns a success that was reported before the final check into a failure: an update in a batch finishes as
    /// soon as Homebrew says it's done, and Homebrew's JSON after the run has the last word.
    func reviseToFailure(_ message: String) {
        guard state == .succeeded else { return }
        drain()
        state = .failed(message)
        phase = StatusText.failed
        finishedAt = .now
        append(.info, StatusText.error(message))
    }

    private func append(_ stream: LogLine.Stream, _ text: String, recordsInConsole: Bool = true) {
        lineCounter += 1
        log.append(LogLine(id: lineCounter, stream: stream, text: text))
        // The expert console shows the same output. Command lines come from the process runner itself, at the
        // moment a process really starts.
        if recordsInConsole {
            switch stream {
            case .stdout: CommandJournal.output(text)
            case .stderr: CommandJournal.output(text, isError: true)
            case .info: CommandJournal.note(text)
            case .command: break
            }
        }
        if log.count > Self.maxLogLines {
            log.removeFirst(log.count - Self.maxLogLines)
        }
    }
}

/// An operation's own status texts.
private enum StatusText {
    static let waiting = String(localized: "Waiting", bundle: #bundle, comment: "Status of a queued install or update.")
    static let starting = String(localized: "Starting", bundle: #bundle, comment: "Status of an install or update.")
    static let failed = String(localized: "Failed", bundle: #bundle, comment: "Status of a failed install or update.")

    /// The failure's line in the operation's log and the console.
    static func error(_ message: String) -> String {
        String(localized: "Error: \(message)", bundle: #bundle, comment: "A line in the log; %@ is the error message.")
    }
}
