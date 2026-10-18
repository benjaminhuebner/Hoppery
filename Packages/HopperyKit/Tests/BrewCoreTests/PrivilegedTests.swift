//
//  PrivilegedTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.10.26.
//

import Foundation
import Synchronization
import Testing
import XPC
@testable import BrewCore

@Suite("Talking to the helper")
struct PrivilegedHelperClientTests {
    private typealias Reply = PrivilegedHelper.Reply

    /// Only a helper that isn't there lets `AdminRunner` fall back to the password dialog; one that stopped while it
    /// worked may have run part of the script.
    @Test func onlyAMissingHelperCountsAsNotFound() {
        #expect(PrivilegedHelper.decodeReply(XPC_ERROR_CONNECTION_INVALID) == .failure(.notFound("Hoppery’s helper")))
        for error in [XPC_ERROR_CONNECTION_INTERRUPTED, XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT,
                      XPC_ERROR_TERMINATION_IMMINENT] {
            guard case .failure(.commandFailed) = PrivilegedHelper.decodeReply(error) else {
                Issue.record("\(error) should be a failure, not a fallback")
                continue
            }
        }
    }

    @Test func decodesAnAnswer() throws {
        let answer = xpc_dictionary_create(nil, nil, 0)
        let data = try JSONEncoder().encode(Reply(exitCode: 0, output: "done"))
        data.withUnsafeBytes { xpc_dictionary_set_data(answer, PrivilegedHelper.replyKey, $0.baseAddress!, $0.count) }
        #expect(PrivilegedHelper.decodeReply(answer) == .success(Reply(exitCode: 0, output: "done")))
        guard case .failure(.commandFailed) = PrivilegedHelper.decodeReply(xpc_dictionary_create(nil, nil, 0)) else {
            Issue.record("an empty answer should be a failure")
            return
        }
    }

    @Test func scriptsMayRunLongerThanOtherRequests() {
        #expect(PrivilegedHelper.timeLimit(for: .runScript("true")) > PrivilegedHelper.scriptTimeLimit)
        #expect(PrivilegedHelper.timeLimit(for: .status) == .seconds(60))
    }

    /// Cancelled before the wait began: the wait doesn't start, it ends with the cancellation at once.
    @Test func aResultBeforeTheWaitIsKept() async {
        let waiter = PrivilegedHelper.ReplyWaiter()
        waiter.resume(with: .failure(CancellationError()))
        waiter.resume(with: .success(Reply(hasPassword: true)))
        let started = Mutex(true)
        await #expect(throws: CancellationError.self) {
            _ = try await withCheckedThrowingContinuation { continuation in
                let began = waiter.start(continuation)
                started.withLock { $0 = began }
            }
        }
        #expect(started.withLock { $0 } == false)
    }
}

@Suite("Scripts in their own process group")
struct ScriptProcessTests {
    private func script(_ text: String, time: Duration = .seconds(30), linger: Duration = .milliseconds(300),
                        onLine: (@Sendable (ProcessLine) -> Void)? = nil) -> ScriptProcess {
        ScriptProcess(executable: "/bin/sh", arguments: ["-c", text], environment: ["PATH": "/usr/bin:/bin"],
                      currentDirectory: URL(fileURLWithPath: "/"), limits: .init(time: time, linger: linger),
                      onLine: onLine)
    }

    @Test func streamsLinesAndCollectsBoth() async {
        let lines = Mutex<[String]>([])
        let result = await script("echo one; echo two >&2; exit 2") { line in
            lines.withLock { $0.append(line.text) }
        }.run()
        #expect(result == .init(ending: .exited, status: 2, output: "one\n", errorOutput: "two\n"))
        #expect(Set(lines.withLock { $0 }) == ["one", "two"])
    }

    @Test func cancellingStopsTheGroup() async throws {
        let started = ContinuousClock.now
        let task = Task { await script("/bin/sleep 30 & /bin/sleep 30; wait").run() }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        let result = await task.value
        #expect(result.ending == .terminated)
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test func cancelledBeforeItStartsNeverRuns() async {
        let marker = FileManager.default.temporaryDirectory.appending(path: "script-\(UUID().uuidString)")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await script("/usr/bin/touch \(ShellCommand.quote(marker.path))").run()
        }
        #expect(await task.value.ending == .terminated)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func aMissingProgramFailsToStart() async {
        let result = await ScriptProcess(executable: "/nonexistent/sh", arguments: [], environment: [:],
                                         currentDirectory: URL(fileURLWithPath: "/"), limits: .init(time: .seconds(5)))
            .run()
        #expect(result.ending == .failedToStart)
        #expect(!result.errorOutput.isEmpty)
    }
}
