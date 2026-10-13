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
}

private extension Duration {
    /// Seconds, for Dispatch.
    var dispatchInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
