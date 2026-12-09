//
//  SharedTasksTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

@testable import BrewCatalog
import Foundation
import Synchronization
import Testing

@Suite("Shared tasks")
struct SharedTasksTests {
    /// Opens once; `wait()` returns when it's open.
    actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }

    @Test func callersShareTheWorkAndOneCancelledCallerDoesntStopIt() async {
        let tasks = SharedTasks<String, String>()
        let gate = Gate()
        let starts = Mutex(0)
        let work: @Sendable () async -> String = {
            starts.withLock { $0 += 1 }
            await gate.wait()
            return Task.isCancelled ? "cancelled" : "done"
        }
        let first = Task { await tasks.run("k", work) }
        #expect(await eventually { starts.withLock { $0 } == 1 })
        let second = Task { await tasks.run("k", work) }
        #expect(await eventually { tasks.callerCount("k") == 2 }, "the second caller joined the running work")
        first.cancel()
        await gate.open()
        #expect(await second.value == "done")
        #expect(await first.value == "done")
        #expect(starts.withLock { $0 } == 1)
        #expect(tasks.callerCount("k") == 0)
        #expect(await tasks.run("k") { "fresh" } == "fresh", "the next call starts new work")
    }

    @Test func workIsCancelledWhenEveryCallerIsGone() async {
        let tasks = SharedTasks<String, String>()
        let started = Mutex(false)
        let caller = Task {
            await tasks.run("k") {
                started.withLock { $0 = true }
                _ = await eventually { Task.isCancelled }
                return Task.isCancelled ? "cancelled" : "done"
            }
        }
        #expect(await eventually { started.withLock { $0 } })
        caller.cancel()
        #expect(await caller.value == "cancelled")
        #expect(await tasks.run("k") { "fresh" } == "fresh", "the next call starts new work")
    }
}
