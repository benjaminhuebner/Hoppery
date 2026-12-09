//
//  SharedTasks.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.08.26.
//

import Foundation
import Synchronization

/// Runs one piece of work per key and lets every concurrent caller for that key wait for it. The work is cancelled
/// once every caller waiting for it was cancelled, so a lookup nobody waits for anymore stops.
final class SharedTasks<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private struct Entry {
        var task: Task<Value, Never>
        var callers: Set<Int>
    }

    private struct State {
        var entries: [Key: Entry] = [:]
        var nextCaller = 0
    }

    private let state = Mutex(State())

    func run(_ key: Key, _ work: @escaping @Sendable () async -> Value) async -> Value {
        let (task, caller) = state.withLock { state -> (Task<Value, Never>, Int) in
            let caller = state.nextCaller
            state.nextCaller &+= 1
            if var entry = state.entries[key] {
                entry.callers.insert(caller)
                state.entries[key] = entry
                return (entry.task, caller)
            }
            let task = Task { await work() }
            state.entries[key] = Entry(task: task, callers: [caller])
            return (task, caller)
        }
        let value = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            leave(key, caller: caller, task: task, cancelsWhenLast: true)
        }
        leave(key, caller: caller, task: task, cancelsWhenLast: false)
        return value
    }

    /// How many callers wait for the work running for `key`.
    func callerCount(_ key: Key) -> Int {
        state.withLock { $0.entries[key]?.callers.count ?? 0 }
    }

    /// Removes `caller`; the last one to leave removes the entry, so the next call starts new work.
    private func leave(_ key: Key, caller: Int, task: Task<Value, Never>, cancelsWhenLast: Bool) {
        let cancel = state.withLock { state -> Bool in
            guard var entry = state.entries[key], entry.task == task, entry.callers.remove(caller) != nil else {
                return false
            }
            if entry.callers.isEmpty {
                state.entries[key] = nil
                return cancelsWhenLast
            }
            state.entries[key] = entry
            return false
        }
        if cancel { task.cancel() }
    }
}

/// Values by key, each until its own expiry date.
final class ExpiringMemory<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private let entries = Mutex<[Key: (value: Value, expires: Date)]>([:])

    func value(_ key: Key) -> Value? {
        entries.withLock { entries in
            guard let entry = entries[key] else { return nil }
            guard entry.expires > .now else {
                entries[key] = nil
                return nil
            }
            return entry.value
        }
    }

    func set(_ value: Value, for key: Key, until expires: Date) {
        entries.withLock { $0[key] = (value, expires) }
    }

    func remove(_ key: Key) {
        entries.withLock { $0[key] = nil }
    }

    func removeAll() {
        entries.withLock { $0.removeAll() }
    }
}
