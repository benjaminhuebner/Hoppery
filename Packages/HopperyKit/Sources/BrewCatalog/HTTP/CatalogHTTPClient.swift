//
//  CatalogHTTPClient.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.07.26.
//

import BrewCore
import Foundation
import Synchronization

/// A remote JSON document that is normalized once and cached in its normalized form.
struct CachedResource<Value: Codable & Sendable>: Sendable {
    /// File name stem in the cache directory. Bump the version suffix when `Value` changes shape.
    var key: String
    var url: URL
    /// How long a cached copy is used without asking the server (`.preferCache`).
    var maxAge: TimeInterval
    var timeout: TimeInterval = 60
    /// Turns the downloaded bytes into the cached value. Runs off the main actor.
    var transform: @Sendable (Data) throws -> Value
}

enum CatalogFetchError: Error, LocalizedError {
    case notCached
    case http(Int, URL)
    case tooLarge(Int)
    case notHTTP
    /// The server said 304 but the cached payload couldn't be read; refetch without validators.
    case notModifiedButUnreadable
    /// The last attempt failed moments ago; not retried until the backoff ends (`.reload` always retries).
    case recentlyFailed(String)

    var errorDescription: String? {
        switch self {
        // Reasons that follow a "Couldn’t load …" line, so no codes or sizes.
        case .notCached: "Nothing is saved on this Mac yet."
        case .http: "The server isn’t answering right now. Try again later."
        case .tooLarge: "The server sent more than expected."
        case .notHTTP: "The server sent an answer Hoppery can’t read."
        case .notModifiedButUnreadable: "The copy saved on this Mac couldn’t be read."
        case .recentlyFailed(let reason): reason
        }
    }

    /// Offline, timeouts, rate limits and server errors may pass; a 4xx or an unexpected response won't.
    static func isTransient(_ error: any Error) -> Bool {
        switch error {
        case CatalogFetchError.http(let status, _): status == 429 || status >= 500
        case is URLError: true
        default: false
        }
    }
}

/// HTTP access for the catalog: conditional GETs (ETag / Last-Modified), freshness windows,
/// an in-memory layer, a disk layer, and coalescing of concurrent loads of the same resource.
final class CatalogHTTPClient: Sendable {
    let session: URLSession
    let store: CatalogDiskStore

    private let memory = Mutex<[String: MemoryEntry]>([:])
    private let inFlight = Mutex<[String: Task<any Sendable, any Error>]>([:])
    /// Network fetches by resource key, shared across policies: a `.reload` and a `.preferCache` that both reach
    /// the network download, transform and write the same index once.
    private let fetches = Mutex<[String: Task<any Sendable, any Error>]>([:])
    /// Last network failure per key, so `.preferCache` rebuilds don't wait on a dead or hanging host again.
    private let failures = Mutex<[String: (date: Date, reason: String)]>([:])
    private static let failureBackoff: TimeInterval = 120

    init(session: URLSession, store: CatalogDiskStore) {
        self.session = session
        self.store = store
    }

    // MARK: Cached resources

    func load<Value>(_ resource: CachedResource<Value>, policy: CachePolicy) async throws -> Value {
        let flightKey = "\(resource.key)|\(policy)"
        let (task, isOwner) = inFlight.withLock { tasks -> (Task<any Sendable, any Error>, Bool) in
            if let running = tasks[flightKey] { return (running, false) }
            let task = Task<any Sendable, any Error> { try await self.resolve(resource, policy: policy) }
            tasks[flightKey] = task
            return (task, true)
        }
        defer {
            if isOwner { _ = inFlight.withLock { $0.removeValue(forKey: flightKey) } }
        }
        let value = try await task.value
        guard let typed = value as? Value else { throw CatalogFetchError.notCached }
        return typed
    }

    func clearMemory() {
        memory.withLock { $0.removeAll() }
        failures.withLock { $0.removeAll() }
    }

    @concurrent
    private func resolve<Value>(_ resource: CachedResource<Value>, policy: CachePolicy) async throws -> Value {
        let key = resource.key
        let meta = cachedMeta(key)

        switch policy {
        case .cachedOnly:
            if let value: Value = cachedValue(key) { return value }
            throw CatalogFetchError.notCached
        case .preferCache:
            if let meta, meta.url == resource.url, Date.now.timeIntervalSince(meta.fetchedAt) < resource.maxAge,
               let value: Value = cachedValue(key) {
                return value
            }
            if let failure = failures.withLock({ $0[key] }), Date.now.timeIntervalSince(failure.date) < Self.failureBackoff {
                if let value: Value = cachedValue(key) { return value }
                throw CatalogFetchError.recentlyFailed(failure.reason)
            }
        case .reload:
            break
        }

        // Only revalidate when the cached copy belongs to the same URL and can actually be read back.
        let canRevalidate = meta?.url == resource.url && (memoryHas(key) || store.hasPayload(key))
        do {
            let value: Value
            do {
                value = try await sharedFetch(resource, validators: canRevalidate ? meta : nil)
            } catch CatalogFetchError.notModifiedButUnreadable {
                value = try await sharedFetch(resource, validators: nil)
            }
            _ = failures.withLock { $0.removeValue(forKey: key) }
            return value
        } catch {
            if error.isCancellation { throw error }
            failures.withLock { $0[key] = (.now, error.brewMessage) }
            if let value: Value = cachedValue(key) {
                catalogLog.notice("Using cached \(key, privacy: .public): \(String(describing: error), privacy: .public)")
                return value
            }
            throw error
        }
    }

    /// Joins a fetch of the same resource that is already running, or starts one. The task removes its own entry
    /// when it finishes, so a retry after `.notModifiedButUnreadable` starts a new fetch.
    private func sharedFetch<Value>(_ resource: CachedResource<Value>, validators: ResourceMeta?) async throws -> Value {
        let key = resource.key
        let task = fetches.withLock { tasks -> Task<any Sendable, any Error> in
            if let running = tasks[key] { return running }
            let task = Task<any Sendable, any Error> {
                defer { _ = self.fetches.withLock { $0.removeValue(forKey: key) } }
                return try await self.fetch(resource, validators: validators)
            }
            tasks[key] = task
            return task
        }
        guard let value = try await task.value as? Value else { throw CatalogFetchError.notCached }
        return value
    }

    private func memoryHas(_ key: String) -> Bool {
        memory.withLock { $0[key] != nil }
    }

    // MARK: Plain requests

    static func request(_ url: URL, timeout: TimeInterval, userAgent: String = UserAgent.hoppery,
                        accept: String = "application/json") -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }

    private static func stream(_ request: URLRequest, maxBytes: Int, truncate: Bool, session: URLSession,
                               delegate: (any URLSessionTaskDelegate)?) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else {
            bytes.task.cancel()
            throw CatalogFetchError.notHTTP
        }
        guard (200..<300).contains(http.statusCode) else {
            bytes.task.cancel()
            throw CatalogFetchError.http(http.statusCode, request.url ?? http.url ?? URL(fileURLWithPath: "/"))
        }
        if !truncate, http.expectedContentLength > Int64(maxBytes) {
            bytes.task.cancel()
            throw CatalogFetchError.tooLarge(maxBytes)
        }
        var data = Data()
        data.reserveCapacity(min(maxBytes, max(0, Int(http.expectedContentLength))))
        var buffer = [UInt8]()
        buffer.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count == buffer.capacity {
                data.append(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            // "At most": a body of exactly `maxBytes` is accepted.
            let count = data.count + buffer.count
            if truncate ? count >= maxBytes : count > maxBytes {
                if truncate { break }
                bytes.task.cancel()
                throw CatalogFetchError.tooLarge(maxBytes)
            }
        }
        data.append(contentsOf: buffer)
        if truncate { bytes.task.cancel() }
        return (data, http)
    }
}
