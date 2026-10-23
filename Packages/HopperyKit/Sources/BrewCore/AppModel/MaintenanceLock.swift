//
//  MaintenanceLock.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Darwin
import Foundation
import Synchronization

/// `~/Library/Application Support/Hoppery/maintenance.lock`: held by whoever runs a scheduled maintenance pass,
/// Hoppery (`HopperyModel.performScheduledMaintenance`) or HopperyAgent (its whole run), so the two never run one
/// at the same time. Two passes would trip over Homebrew's locks and update the same apps at once. Whoever finds it
/// held skips its pass; Hoppery tries again on its next schedule tick. What the user starts in Hoppery doesn't
/// take it (Homebrew's own locks keep those in order).
///
/// An advisory `flock`, taken without waiting. The system lets go of it when the process ends, also when it crashes,
/// so a file left behind never blocks a pass. Within one process it's shared: HopperyAgent holds it for its run,
/// and the model's pass inside that run takes it again.
public final class MaintenanceLock: Sendable {
    public static var defaultURL: URL {
        ShellEnvironment.applicationSupportDirectory.appending(path: "maintenance.lock", directoryHint: .notDirectory)
    }

    /// The open lock files of this process and how many holders each has. The last holder closes the file, which
    /// lets go of the lock.
    private struct Entry {
        /// -1 when the file couldn't be locked for another reason than another process holding it.
        let descriptor: Int32
        var holders: Int
    }
    private static let entries = Mutex<[String: Entry]>([:])

    private let path: String
    private let isReleased = Mutex(false)

    private init(path: String) {
        self.path = path
    }

    deinit { release() }

    /// Takes the lock without waiting.
    /// - Returns: nil while another process holds it. A lock file that can't be opened or locked at all (a file
    ///   system without `flock`) doesn't stop maintenance: the lock then holds nothing.
    public static func acquire(at url: URL = defaultURL) -> MaintenanceLock? {
        let path = url.standardizedFileURL.path
        return entries.withLock { entries -> MaintenanceLock? in
            if var entry = entries[path] {
                entry.holders += 1
                entries[path] = entry
                return MaintenanceLock(path: path)
            }
            var descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            if descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                let reason = errno
                close(descriptor)
                if reason == EWOULDBLOCK { return nil }
                descriptor = -1
            }
            entries[path] = Entry(descriptor: descriptor, holders: 1)
            return MaintenanceLock(path: path)
        }
    }

    /// Lets go of this hold (also when the value goes away). Repeated calls do nothing.
    public func release() {
        let first = isReleased.withLock { released in
            defer { released = true }
            return !released
        }
        guard first else { return }
        Self.entries.withLock { entries in
            guard var entry = entries[path] else { return }
            entry.holders -= 1
            if entry.holders > 0 {
                entries[path] = entry
            } else {
                entries[path] = nil
                if entry.descriptor >= 0 { close(entry.descriptor) }
            }
        }
    }
}
