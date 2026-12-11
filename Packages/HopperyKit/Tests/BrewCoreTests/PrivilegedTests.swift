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

@Suite("Talking to the helper", .timeLimit(.minutes(1)))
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
    }

    /// The answer, cancellation and the time limit race; the wait ends exactly once, with the first of them.
    @Test func theWaitEndsOnceWithTheFirstResult() async throws {
        let waiter = PrivilegedHelper.ReplyWaiter()
        let reply = try await withCheckedThrowingContinuation { continuation in
            #expect(waiter.start(continuation))
            waiter.resume(with: .success(Reply(hasPassword: true)))
            waiter.resume(with: .failure(CancellationError()))
            waiter.resume(with: .success(Reply(hasPassword: false)))
        }
        #expect(reply.hasPassword == true)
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

    /// An unsigned or ad-hoc signed process (this test runner) is none of Hoppery's parts.
    @Test func unsignedCodeIsNoneOfHopperysParts() {
        let parts = [HopperyCode.appIdentifier, HopperyCode.agentIdentifier, HopperyCode.askpassIdentifier]
        #expect(HopperyCode.signingIdentifier(ofProcess: getpid(), team: "A1B2C3D4E5", among: parts) == nil)
        #expect(HopperyCode.signingIdentifier(ofProcess: -1, team: "A1B2C3D4E5", among: parts) == nil)
    }

    /// A copy that isn't translocated is where it is; the lookup must not invent another place for it.
    @Test func untranslocatedBundleKeepsItsPlace() {
        #expect(HopperyCode.originalURL(ofTranslocated: URL(fileURLWithPath: "/System/Applications/Calculator.app")) == nil)
        #expect(HopperyCode.originalURL(ofTranslocated: Bundle.main.bundleURL) == nil)
    }
}

@Suite("Scripts in their own process group", .timeLimit(.minutes(1)))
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

/// What the helper reads about the processes that ask it for something.
@Suite struct ProcessTableTests {
    @Test func knowsThisProcess() throws {
        let pid = getpid()
        #expect(ProcessTable.parent(of: pid) == getppid())
        #expect(ProcessTable.owner(of: pid) == getuid())
        let path = try #require(ProcessTable.executablePath(of: pid))
        #expect(FileManager.default.isExecutableFile(atPath: path))
        #expect(ProcessTable.ancestors(of: pid).first == getppid())
    }

    @Test func aProcessThatDoesNotExistHasNothing() {
        // Above the highest pid macOS gives out.
        let nobody: pid_t = 9_999_999
        #expect(ProcessTable.parent(of: nobody) == nil)
        #expect(ProcessTable.owner(of: nobody) == nil)
        #expect(ProcessTable.executablePath(of: nobody) == nil)
        #expect(ProcessTable.ancestors(of: nobody).isEmpty)
    }

    @Test func ancestorsStopAtLaunchdAtALoopAndAtTheLimit() {
        let parents: [pid_t: pid_t] = [50: 40, 40: 30, 30: 1, 7: 8, 8: 7]
        #expect(ProcessTable.ancestors(of: 50) { parents[$0] } == [40, 30])
        #expect(ProcessTable.ancestors(of: 7) { parents[$0] } == [8, 7])
        #expect(ProcessTable.ancestors(of: 50, limit: 1) { parents[$0] } == [40])
    }
}

@Suite struct FileDigestTests {
    private static let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    @Test func aFilesDigestIsThatOfItsContents() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "hoppery-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        #expect(try FileDigest.sha256Hex(of: file) == Self.abc)
        #expect(Data("abc".utf8).sha256Hex == Self.abc)
        try FileManager.default.removeItem(at: file)
        #expect(throws: (any Error).self) { try FileDigest.sha256Hex(of: file) }
    }
}
