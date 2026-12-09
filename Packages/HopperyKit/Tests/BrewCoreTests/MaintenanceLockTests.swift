//
//  MaintenanceLockTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

@testable import BrewCore
import Darwin
import Foundation
import Testing

/// Hoppery and HopperyAgent never run a scheduled maintenance pass at the same time.
@MainActor
@Suite("Maintenance lock", .timeLimit(.minutes(1)))
struct MaintenanceLockTests {
    private let url = FileManager.default.temporaryDirectory.appending(path: "maintenance-\(UUID().uuidString).lock")

    /// Locks the file the way another process does: an open file of its own and its own `flock`.
    /// - Returns: the descriptor holding the lock, or nil when someone else holds it.
    private func lockElsewhere() -> Int32? {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return descriptor }
        close(descriptor)
        return nil
    }

    /// A child process that a parallel test forks keeps an inherited descriptor, and with it the lock, until it execs.
    private func waitUntilUnlocked() async throws {
        for _ in 0..<100 {
            if let descriptor = lockElsewhere() {
                close(descriptor)
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("the lock stayed held")
    }

    @Test func heldLockKeepsOthersOutUntilReleased() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let lock = try #require(MaintenanceLock.acquire(at: url))
        #expect(lockElsewhere() == nil)
        lock.release()
        let other = try #require(lockElsewhere(), "released")
        close(other)
    }

    @Test func lockHeldElsewhereIsNotTaken() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let other = try #require(lockElsewhere())
        #expect(MaintenanceLock.acquire(at: url) == nil)
        close(other)  // what happens when the other process ends
        let lock = try #require(MaintenanceLock.acquire(at: url))
        lock.release()
    }

    @Test func oneProcessSharesItsLock() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        // HopperyAgent holds it for its run; the model's pass inside that run takes it again.
        let run = try #require(MaintenanceLock.acquire(at: url))
        let pass = try #require(MaintenanceLock.acquire(at: url))
        pass.release()
        pass.release()  // a second release of the same hold does nothing
        #expect(lockElsewhere() == nil, "the run still holds it")
        run.release()
        let other = try #require(lockElsewhere())
        close(other)
    }

    @Test func scheduledPassWaitsWhileTheOtherProcessRunsOne() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let model = HopperyModel.preview(pace: 0)
        model.preferences.lastUpdateCheck = nil
        model.preferences.autoUpdateApps = false

        let agent = try #require(lockElsewhere())
        #expect(await !model.performScheduledMaintenance(lockURL: url))
        #expect(model.operations.isEmpty)
        #expect(model.preferences.lastUpdateCheck == nil, "still due, so the scheduler tries again")
        #expect(model.isMaintenanceDue)

        close(agent)
        try await waitUntilUnlocked()
        #expect(await model.performScheduledMaintenance(lockURL: url))
        #expect(model.operations.contains { $0.kind == .maintenance })
        #expect(model.preferences.lastUpdateCheck != nil)
        // Let go of once the pass is over.
        let other = try #require(lockElsewhere())
        close(other)
    }
}
