//
//  ScriptProcess.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import Darwin
import Foundation
import Synchronization

/// Runs a script nobody vouches for (a root script in Hoppery's helper, a developer's uninstall script) in a process
/// group of its own, and never waits on it forever.
///
/// - Output is read as it arrives. Each stream keeps its last `Limits.outputBytes` bytes, where the errors are.
/// - A program the script leaves running in the background (`daemon &`) keeps the pipes open. Collecting stops
///   `Limits.linger` after the script exited; what that program prints later is read and dropped, so it never blocks
///   on a full pipe or dies of SIGPIPE. It keeps running: it may be the point of the script (a restarted service).
/// - After `Limits.time`, or on `terminate()`, the script's process group gets SIGTERM and, `killDelay` later,
///   SIGKILL, so what it started goes too (unless that left the group itself).
///
/// `Process` starts the script as the leader of a new process group; when it doesn't (checked after launch), only the
/// script itself is signalled.
public final class ScriptProcess: @unchecked Sendable {
    public struct Limits: Sendable, Equatable {
        /// The longest the script may run.
        public var time: Duration
        /// How long output is still collected after the script exited.
        public var linger: Duration
        /// The most output kept per stream.
        public var outputBytes: Int

        public init(time: Duration, linger: Duration = .seconds(5), outputBytes: Int = 1 << 20) {
            self.time = time; self.linger = linger; self.outputBytes = outputBytes
        }
    }

    public struct Result: Sendable, Equatable {
        public enum Ending: Sendable, Equatable {
            /// The script exited; `status` is its exit status (128 + n when signal n ended it).
            case exited
            /// Stopped after `Limits.time`.
            case timedOut
            /// Stopped by `terminate()`.
            case terminated
            /// Never ran; `errorOutput` says why.
            case failedToStart
        }

        public var ending: Ending
        public var status: Int32
        public var output: String
        public var errorOutput: String
    }

    /// Between SIGTERM and SIGKILL.
    static let killDelay: Duration = .seconds(5)

    private let process = Process()
    private let pipes = [Pipe(), Pipe()]
    private let limits: Limits
    private let onLine: (@Sendable (ProcessLine) -> Void)?
    private let queue = DispatchQueue(label: "com.benjaminhuebner.Hoppery.script")
    private let state = Mutex(State())

    private struct State {
        var completion: (@Sendable (Result) -> Void)?
        var finished = false
        /// What the script's signals go to: its pid, negated when it leads its own process group.
        var target: pid_t?
        var stop: Result.Ending?
        var exitStatus: Int32?
        var openStreams = 2
        var data = [Data(), Data()]
        var splitters = [LineSplitter(), LineSplitter()]
    }

    /// - Parameter onLine: every output line as it arrives, on a background queue.
    public init(executable: String, arguments: [String], environment: [String: String], currentDirectory: URL,
                limits: Limits, onLine: (@Sendable (ProcessLine) -> Void)? = nil) {
        self.limits = limits
        self.onLine = onLine
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = currentDirectory
    }

    /// Runs the script to its end, blocking the calling thread (Hoppery's helper answers one request per connection).
    public func runAndWait() -> Result {
        let done = DispatchSemaphore(value: 0)
        let result = Mutex<Result?>(nil)
        start { finished in
            result.withLock { $0 = finished }
            done.signal()
        }
        done.wait()
        return result.withLock { $0 } ?? Result(ending: .failedToStart, status: 127, output: "", errorOutput: "")
    }

    /// Runs the script to its end. Cancelling the task stops it like `terminate()`.
    public func run() async -> Result {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                start { continuation.resume(returning: $0) }
            }
        } onCancel: {
            terminate()
        }
    }

    /// Starts the script. `completion` runs exactly once, on a background queue, when it is over.
    public func start(_ completion: @escaping @Sendable (Result) -> Void) {
        let stoppedEarly = state.withLock { s in
            s.completion = completion
            return s.stop
        }
        if let stoppedEarly {
            finish(Result(ending: stoppedEarly, status: -1, output: "", errorOutput: ""))
            return
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipes[0]
        process.standardError = pipes[1]
        process.terminationHandler = { [self] process in
            let status = process.terminationReason == .uncaughtSignal
                ? 128 + process.terminationStatus : process.terminationStatus
            // The handler holds this object and `Process` the handler: let both go, the helper runs for days.
            process.terminationHandler = nil
            didExit(status: status)
        }
        do {
            try process.run()
        } catch {
            // `AdminRunner` shows the last error line to the user; the program and macOS's reason go on the line
            // before it, for the console.
            let path = process.executableURL?.path ?? "the script"
            finish(Result(ending: .failedToStart, status: 127, output: "",
                          errorOutput: "\(path): \(error.localizedDescription)\nCouldn’t start this step. Try again."))
            return
        }
        let pid = process.processIdentifier
        let target = getpgid(pid) == pid ? -pid : pid
        let stopNow = state.withLock { s in
            s.target = target
            return s.stop != nil && s.exitStatus == nil
        }
        watch(0)
        watch(1)
        if stopNow { signal(target) }
        queue.asyncAfter(deadline: .now() + limits.time.dispatchInterval) { [weak self] in self?.stop(.timedOut) }
    }

    /// Stops the script and everything in its process group. After the script exited, it only stops collecting.
    public func terminate() {
        stop(.terminated)
    }

    // MARK: Implementation

    private func stop(_ ending: Result.Ending) {
        enum Action { case nothing, finishNow, signal(pid_t) }
        let action: Action = state.withLock { s in
            guard !s.finished else { return .nothing }
            if s.exitStatus != nil { return .finishNow }
            guard s.stop == nil else { return .nothing }
            s.stop = ending
            // Not launched yet: `start` sees the flag.
            return s.target.map { .signal($0) } ?? .nothing
        }
        switch action {
        case .nothing: break
        case .finishNow: finishCollecting()
        case .signal(let target): signal(target)
        }
    }

    private func signal(_ target: pid_t) {
        kill(target, SIGTERM)
        // Also when the script itself is gone by then: something it started may have ignored SIGTERM. The group's id
        // can't be reused while the group has members.
        queue.asyncAfter(deadline: .now() + Self.killDelay.dispatchInterval) { _ = kill(target, SIGKILL) }
    }

    private func watch(_ stream: Int) {
        let handle = pipes[stream].fileHandleForReading
        let fd = handle.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [self] in
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            while true {
                let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if count > 0 {
                    received(Data(buffer[0..<count]), stream: stream)
                } else if count < 0, errno == EINTR {
                    continue
                } else if count < 0, errno == EAGAIN {
                    return
                } else {
                    source.cancel()
                    return
                }
            }
        }
        source.setCancelHandler { [self] in
            try? handle.close()
            streamClosed(stream)
        }
        source.activate()
    }

    private func received(_ data: Data, stream: Int) {
        let lines: [ProcessLine] = state.withLock { s in
            // Collecting has stopped: a lingering program's output is read and dropped.
            guard !s.finished else { return [] }
            s.data[stream].append(data)
            if s.data[stream].count > 2 * limits.outputBytes {
                s.data[stream] = Data(s.data[stream].suffix(limits.outputBytes))
            }
            guard onLine != nil else { return [] }
            return s.splitters[stream].feed(data, stream: stream == 0 ? .stdout : .stderr)
        }
        if let onLine { lines.forEach(onLine) }
    }

    private func streamClosed(_ stream: Int) {
        let (lines, done): ([ProcessLine], Bool) = state.withLock { s in
            s.openStreams -= 1
            guard !s.finished else { return ([], false) }
            let rest = onLine != nil ? s.splitters[stream].flush(stream: stream == 0 ? .stdout : .stderr) : []
            return (rest, s.openStreams == 0 && s.exitStatus != nil)
        }
        if let onLine { lines.forEach(onLine) }
        if done { finishCollecting() }
    }

    private func didExit(status: Int32) {
        let streamsDone = state.withLock { s in
            s.exitStatus = status
            return s.openStreams == 0
        }
        if streamsDone {
            finishCollecting()
        } else {
            queue.asyncAfter(deadline: .now() + limits.linger.dispatchInterval) { [weak self] in self?.finishCollecting() }
        }
    }

    /// Builds the result from what was collected, once the script exited.
    private func finishCollecting() {
        let result: Result? = state.withLock { s in
            guard !s.finished, let status = s.exitStatus else { return nil }
            func text(_ stream: Int) -> String {
                ANSI.strip(String(decoding: s.data[stream].suffix(limits.outputBytes), as: UTF8.self))
            }
            return Result(ending: s.stop ?? .exited, status: status, output: text(0), errorOutput: text(1))
        }
        if let result { finish(result) }
    }

    private func finish(_ result: Result) {
        let completion: (@Sendable (Result) -> Void)? = state.withLock { s in
            guard !s.finished else { return nil }
            s.finished = true
            s.data = [Data(), Data()]
            s.splitters = [LineSplitter(), LineSplitter()]
            defer { s.completion = nil }
            return s.completion
        }
        completion?(result)
    }
}

private extension Duration {
    /// Seconds, for Dispatch.
    var dispatchInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
