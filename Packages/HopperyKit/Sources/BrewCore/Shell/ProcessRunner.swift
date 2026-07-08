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
    /// Runs a command and collects its output.
    /// - Cancellation terminates the process (SIGTERM, then SIGKILL after a grace period) and throws `CancellationError`.
    ///   A task that is already cancelled doesn't start it at all.
    /// - Throws `BrewError.launchFailed` if the executable can't be started; a non-zero exit is *not* an error here.
    public static func run(_ command: ShellCommand, timeout: Duration? = nil) async throws -> ProcessResult {
        try await stream(command, timeout: timeout, onLine: nil)
    }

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

// MARK: - Implementation

private final class RunningProcess: @unchecked Sendable {
    private let command: ShellCommand
    private let onLine: (@Sendable (ProcessLine) -> Void)?
    private let process = Process()
    /// Keeps pipe objects (and their file descriptors) alive while the read loops run.
    private var pipes: [Pipe] = []

    private struct State {
        var stdout = Data()
        var stderr = Data()
        var openStreams = 0
        var exited = false
        var exitCode: Int32 = 0
        /// `process.run()` returned. Before that, the `Process` must not be touched from other threads.
        var launched = false
        var cancelled = false
        var timedOut = false
        var continuation: CheckedContinuation<ProcessResult, Error>?
        var resumed = false
        var splitters: [ProcessLine.Stream: LineSplitter] = [:]
    }

    private let state = Mutex(State())

    init(command: ShellCommand, onLine: (@Sendable (ProcessLine) -> Void)?) {
        self.command = command
        self.onLine = onLine
    }

    func start() async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
            // A task that is already cancelled runs the cancellation handler before this point: don't launch at all.
            let early: Error? = state.withLock { s in
                s.continuation = continuation
                if s.cancelled { return CancellationError() }
                if s.timedOut { return BrewError.timedOut(command.shortDisplayString) }
                return nil
            }
            if let early {
                resume(with: .failure(early))
                return
            }
            do {
                try launch()
            } catch {
                resume(with: .failure(error))
            }
        }
    }

    func terminate(timedOut: Bool = false) {
        let shouldSignal = state.withLock { s -> Bool in
            if timedOut { s.timedOut = true } else { s.cancelled = true }
            // Not launched yet: `start()` / `launch()` see the flag and don't start (or immediately stop) the process.
            return s.launched && !s.exited
        }
        if shouldSignal { signal() }
    }

    /// SIGTERM, then SIGKILL after a grace period. Only called once `process.run()` has returned.
    private func signal() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [process] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    /// Records a successful launch. Returns true when cancellation or the timeout arrived while `process.run()`
    /// was in flight (`terminate()` couldn't signal then), so the caller must stop the process now.
    private func markLaunched() -> Bool {
        state.withLock { s in
            s.launched = true
            return s.cancelled || s.timedOut
        }
    }

    private func launch() throws {
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.environment = command.environment
        if let dir = command.currentDirectory { process.currentDirectoryURL = dir }

        process.terminationHandler = { [weak self] proc in
            self?.didExit(code: proc.terminationStatus)
        }

        let out = Pipe()
        let err = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        state.withLock { $0.openStreams = 2 }
        do {
            try process.run()
        } catch {
            throw BrewError.launchFailed(command.shortDisplayString, error.localizedDescription)
        }
        let stopNow = markLaunched()
        pipes = [out, err]
        readLoop(fd: out.fileHandleForReading.fileDescriptor, stream: .stdout)
        readLoop(fd: err.fileHandleForReading.fileDescriptor, stream: .stderr)
        if stopNow { signal() }
    }

    /// Blocking read loop on a background queue, until the pipe reports end of file or an error.
    private func readLoop(fd: Int32, stream: ProcessLine.Stream) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let bufferSize = 16 * 1024
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 1)
            defer { buffer.deallocate() }
            while true {
                let n = read(fd, buffer, bufferSize)
                if n > 0 {
                    received(Data(bytes: buffer, count: n), stream: stream)
                } else if n < 0 && (errno == EINTR || errno == EAGAIN) {
                    continue
                } else {
                    break
                }
            }
            streamClosed(stream)
        }
    }

    private func received(_ data: Data, stream: ProcessLine.Stream) {
        let lines: [ProcessLine] = state.withLock { s in
            // Already finished (forced after the exit grace period): drop late output from a lingering grandchild.
            guard !s.resumed else { return [] }
            if stream == .stdout { s.stdout.append(data) } else { s.stderr.append(data) }
            guard onLine != nil else { return [] }
            var splitter = s.splitters[stream] ?? LineSplitter()
            let out = splitter.feed(data, stream: stream)
            s.splitters[stream] = splitter
            return out
        }
        if let onLine { lines.forEach(onLine) }
    }

    private func streamClosed(_ stream: ProcessLine.Stream) {
        let (flushed, done): ([ProcessLine], Bool) = state.withLock { s in
            s.openStreams -= 1
            guard !s.resumed else { return ([], false) }
            var splitter = s.splitters[stream] ?? LineSplitter()
            let rest = onLine != nil ? splitter.flush(stream: stream) : []
            s.splitters[stream] = splitter
            return (rest, s.openStreams <= 0 && s.exited)
        }
        if let onLine { flushed.forEach(onLine) }
        if done { finishIfPossible() }
    }

    private func didExit(code: Int32) {
        let streamsDone = state.withLock { s -> Bool in
            s.exited = true
            s.exitCode = code
            return s.openStreams <= 0
        }
        if streamsDone {
            finishIfPossible()
        } else {
            // A grandchild may keep the pipe open (e.g. a spawned daemon). Don't wait forever.
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.finishIfPossible(force: true)
            }
        }
    }

    private func finishIfPossible(force: Bool = false) {
        // Build the result and mark it resumed in one step, so a forced finish racing a normal one can't
        // deliver the (then emptied) buffers.
        let finished: (CheckedContinuation<ProcessResult, Error>?, Result<ProcessResult, Error>)? = state.withLock { s in
            guard s.exited, force || s.openStreams <= 0, !s.resumed else { return nil }
            let result: Result<ProcessResult, Error>
            if s.cancelled {
                result = .failure(CancellationError())
            } else if s.timedOut {
                result = .failure(BrewError.timedOut(command.shortDisplayString))
            } else {
                result = .success(ProcessResult(
                    exitCode: s.exitCode,
                    stdout: ANSI.strip(String(decoding: s.stdout, as: UTF8.self)),
                    stderr: ANSI.strip(String(decoding: s.stderr, as: UTF8.self))
                ))
            }
            s.resumed = true
            let continuation = s.continuation
            s.continuation = nil
            // A read loop blocked on a pipe a grandchild keeps open retains this object; don't let it hold the output.
            s.stdout = Data()
            s.stderr = Data()
            s.splitters = [:]
            return (continuation, result)
        }
        if let (continuation, result) = finished { continuation?.resume(with: result) }
    }

    private func resume(with result: Result<ProcessResult, Error>) {
        let continuation: CheckedContinuation<ProcessResult, Error>? = state.withLock { s in
            guard !s.resumed else { return nil }
            s.resumed = true
            let c = s.continuation
            s.continuation = nil
            return c
        }
        continuation?.resume(with: result)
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
