//
//  ImageStore.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.08.26.
//

import BrewCore
import Foundation
import ImageIO
import Synchronization

/// Two-level image cache: an in-memory LRU (bytes-capped) and a disk folder with hashed file names that is
/// trimmed least-recently-used first once it grows past its cap.
final class ImageStore: Sendable {
    let directory: URL
    let maxDiskBytes: Int
    let maxMemoryBytes = 64 * 1024 * 1024

    private struct MemoryState {
        var entries: [String: (data: Data, tick: UInt64)] = [:]
        var bytes = 0
        var tick: UInt64 = 0
    }

    private let memoryState = Mutex(MemoryState())
    /// Known disk usage; nil until measured on the first write.
    private let diskBytes = Mutex<Int?>(nil)
    /// URLs that recently failed (404, not an image, offline) → retry after this date.
    private let failures = Mutex<[String: Date]>([:])

    init(directory: URL, maxDiskBytes: Int) {
        self.directory = directory
        self.maxDiskBytes = maxDiskBytes
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: Memory

    func memory(_ key: String) -> Data? {
        memoryState.withLock { state in
            guard let entry = state.entries[key] else { return nil }
            state.tick &+= 1
            state.entries[key] = (entry.data, state.tick)
            return entry.data
        }
    }

    func setMemory(_ data: Data, for key: String) {
        memoryState.withLock { state in
            state.tick &+= 1
            if let old = state.entries[key] { state.bytes -= old.data.count }
            state.entries[key] = (data, state.tick)
            state.bytes += data.count
            guard state.bytes > maxMemoryBytes else { return }
            let target = maxMemoryBytes * 3 / 4
            for (oldKey, entry) in state.entries.sorted(by: { $0.value.tick < $1.value.tick }) {
                guard state.bytes > target else { break }
                state.entries[oldKey] = nil
                state.bytes -= entry.data.count
            }
        }
    }

    // MARK: Disk

    private func fileURL(_ key: String) -> URL {
        directory.appending(path: String(key.sha256Hex.prefix(40)) + ".img")
    }

    func disk(_ key: String) -> Data? {
        let url = fileURL(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Modification date doubles as "last used" for the LRU trim.
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path)
        return data
    }

    func setDisk(_ data: Data, for key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (try? data.write(to: fileURL(key), options: .atomic)) != nil else { return }
        let needsTrim = diskBytes.withLock { known -> Bool in
            // The first measurement already counts the file just written.
            let current = known.map { $0 + data.count } ?? measureDisk()
            known = current
            return current > maxDiskBytes
        }
        if needsTrim { trimDisk() }
    }

    private func measureDisk() -> Int {
        files().reduce(0) { $0 + $1.size }
    }

    private func files() -> [(url: URL, size: Int, used: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else {
            return []
        }
        return urls.compactMap { url in
            guard url.pathExtension == "img", let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }

    /// Deletes least recently used files until the folder is at 80 % of its cap.
    private func trimDisk() {
        let all = files().sorted { $0.used < $1.used }
        var total = all.reduce(0) { $0 + $1.size }
        let target = maxDiskBytes * 4 / 5
        for file in all where total > target {
            if (try? FileManager.default.removeItem(at: file.url)) != nil { total -= file.size }
        }
        diskBytes.withLock { $0 = total }
    }

    func removeAll() {
        memoryState.withLock { $0 = MemoryState() }
        failures.withLock { $0.removeAll() }
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        diskBytes.withLock { $0 = 0 }
    }

    // MARK: Failures

    func isFailing(_ key: String) -> Bool {
        failures.withLock { failures in
            guard let until = failures[key] else { return false }
            if until > .now { return true }
            failures[key] = nil
            return false
        }
    }

    func markFailed(_ key: String, for interval: TimeInterval) {
        failures.withLock { $0[key] = .now.addingTimeInterval(interval) }
    }

    // MARK: Validation

    /// True when ImageIO recognizes the data as an image (guards against caching HTML error pages).
    static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetType(source) != nil && CGImageSourceGetCount(source) > 0
    }
}
