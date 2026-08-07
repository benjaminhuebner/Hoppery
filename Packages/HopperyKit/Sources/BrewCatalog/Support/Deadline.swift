//
//  Deadline.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.08.26.
//

import Foundation

/// Runs `operation`, cancelling it and throwing `URLError(.timedOut)` after `seconds` in total. A request's
/// `timeoutInterval` only bounds the wait between packets, so a server that trickles bytes could hold the caller.
func withDeadline<T: Sendable>(_ seconds: TimeInterval,
                               _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask(operation: operation)
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw URLError(.timedOut)
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw CancellationError() }
        return first
    }
}
