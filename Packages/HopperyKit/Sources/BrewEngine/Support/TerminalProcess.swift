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

private final class TerminalSession: @unchecked Sendable {
    private struct State {
        var output = Data()
        var splitter = TerminalLineSplitter()
        var streamOpen = true
        /// `process.run()` has returned. Other threads may touch `process` only after seeing this under the lock.
        var launched = false
        var exited = false
        var exitCode: Int32 = 0
        /// The caller's task was cancelled before the child exited.
        var cancelled = false
        var continuation: CheckedContinuation<ProcessResult, Error>?
        var resumed = false
    }

    private static let maxRetainedOutput = 512 * 1024
    /// Time Homebrew gets after SIGINT to run its `ensure` blocks (temp cleanup, staged-download purge, DMG detach,
    /// keg restore) before SIGTERM, and the extra time before SIGKILL.
    private static let interruptGrace: Double = 10
    private static let terminateGrace: Double = 5

    private let command: ShellCommand
    private let onLine: @Sendable (ProcessLine) -> Void
    // `Process` isn't Sendable; it is only mutated before launch, and other threads read it only once
    // `State.launched` is set (the lock orders those reads after `run()`).
    private let process = Process()
    private let state = Mutex(State())

    init(command: ShellCommand, onLine: @escaping @Sendable (ProcessLine) -> Void) {
        self.command = command
        self.onLine = onLine
    }

    func start() async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
            let cancelledEarly = state.withLock { s -> Bool in
                s.continuation = continuation
                return s.cancelled
            }
            if cancelledEarly {
                resume(with: .failure(CancellationError()))
                return
            }
            do {
                try launch()
            } catch {
                resume(with: .failure(error))
            }
        }
    }

    func cancel() {
        let shouldSignal = state.withLock { s -> Bool in
            // Once the child has exited its real result stands; a late cancel doesn't turn it into "Cancelled".
            guard !s.exited else { return false }
            s.cancelled = true
            // Before launch `start()` or `launch()` picks the request up; never touch `process` before then.
            return s.launched
        }
        if shouldSignal { signal() }
    }

    /// Stops the child the way Ctrl-C in a terminal does, escalating only if it doesn't exit.
    ///
    /// Foundation's `Process` makes the child the leader of its own process group, so the whole group gets the
    /// signal: Ruby ignores SIGINT while a `Kernel.system` child runs, and `brew update` expects its jobs to see
    /// it too. Homebrew only cleans up on SIGINT (download cancel, keg restore/relink; `Utils::Interrupts.ignore`
    /// defers it in critical sections), so SIGTERM and SIGKILL follow only after a long grace period.
    private func signal() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        guard pid > 0 else { return }  // kill(-0, …) would signal Hoppery's own process group
        Self.send(SIGINT, to: pid)
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.interruptGrace) { [process] in
            guard process.isRunning else { return }
            Self.send(SIGTERM, to: pid)
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.terminateGrace) {
                if process.isRunning { Self.send(SIGKILL, to: pid) }
            }
        }
    }

    /// Signals the child's process group, or just the child if it doesn't lead one.
    private static func send(_ signal: Int32, to pid: pid_t) {
        if kill(-pid, signal) != 0 { kill(pid, signal) }
    }

    private func launch() throws {
        var primary: Int32 = -1
        var secondary: Int32 = -1
        var size = winsize(ws_row: TerminalProcess.rows, ws_col: TerminalProcess.columns, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&primary, &secondary, nil, nil, &size) == 0 else {
            throw BrewError.launchFailed(command.shortDisplayString, "Couldn’t open a terminal for it.")
        }

        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.environment = command.environment
        if let dir = command.currentDirectory { process.currentDirectoryURL = dir }

        let secondaryHandle = FileHandle(fileDescriptor: secondary, closeOnDealloc: false)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = secondaryHandle
        process.standardError = secondaryHandle
        process.terminationHandler = { [weak self] proc in
            self?.didExit(code: proc.terminationStatus)
        }

        do {
            try process.run()
        } catch {
            close(primary)
            close(secondary)
            throw BrewError.launchFailed(command.shortDisplayString, error.localizedDescription)
        }
        // The child holds its own copy; closing ours lets the primary side report EOF/EIO when the child exits.
        close(secondary)
        readLoop(fd: primary)

        // Publish the running process. A cancel that arrived while launching is delivered now.
        let pending = state.withLock { s -> Bool in
            s.launched = true
            return s.cancelled && !s.exited
        }
        if pending { signal() }
    }

    private func readLoop(fd: Int32) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let bufferSize = 16 * 1024
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 1)
            defer { buffer.deallocate() }
            while true {
                let n = read(fd, buffer, bufferSize)
                if n > 0 {
                    received(UnsafeRawBufferPointer(start: buffer, count: n))
                } else if n < 0 && (errno == EINTR || errno == EAGAIN) {
                    continue
                } else {
                    break
                }
            }
            close(fd)
            streamClosed()
        }
    }

    private func received(_ bytes: UnsafeRawBufferPointer) {
        let lines: [ProcessLine] = state.withLock { s in
            s.output.append(contentsOf: bytes)
            if s.output.count > Self.maxRetainedOutput * 2 {
                s.output = Data(s.output.suffix(Self.maxRetainedOutput))
            }
            return s.splitter.feed(bytes)
        }
        lines.forEach(onLine)
    }

    private func streamClosed() {
        let (rest, done): ([ProcessLine], Bool) = state.withLock { s in
            let rest = s.splitter.flush()
            s.streamOpen = false
            return (rest, s.exited)
        }
        rest.forEach(onLine)
        if done { finishIfPossible() }
    }

    private func didExit(code: Int32) {
        let streamDone = state.withLock { s -> Bool in
            s.exited = true
            s.exitCode = code
            return !s.streamOpen
        }
        if streamDone {
            finishIfPossible()
        } else {
            // A grandchild may keep the terminal open (e.g. a daemon started by a post-install step).
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.finishIfPossible(force: true)
            }
        }
    }

    private func finishIfPossible(force: Bool = false) {
        let result: Result<ProcessResult, Error>? = state.withLock { s in
            guard s.exited, force || !s.streamOpen, !s.resumed else { return nil }
            if s.cancelled { return .failure(CancellationError()) }
            let text = ANSI.strip(String(decoding: s.output.suffix(Self.maxRetainedOutput), as: UTF8.self))
            return .success(ProcessResult(exitCode: s.exitCode, stdout: text, stderr: ""))
        }
        if let result { resume(with: result) }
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
