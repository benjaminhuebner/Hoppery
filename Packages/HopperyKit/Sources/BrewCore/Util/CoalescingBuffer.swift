//
//  CoalescingBuffer.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.08.26.
//

import Synchronization

/// Thread-safe FIFO of events that are recorded on any thread and applied in batches somewhere else (operation
/// events and console lines on the main actor). `append` returns true when a drain must be scheduled: once per
/// batch, however many events arrive before `takeAll`.
final class CoalescingBuffer<Event: Sendable>: Sendable {
    private let storage = Mutex<(events: [Event], scheduled: Bool)>(([], false))

    func append(_ event: Event) -> Bool {
        storage.withLock { state in
            state.events.append(event)
            if state.scheduled { return false }
            state.scheduled = true
            return true
        }
    }

    func takeAll() -> [Event] {
        storage.withLock { state in
            let events = state.events
            state.events = []
            state.scheduled = false
            return events
        }
    }
}
