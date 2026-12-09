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
        case .notCached: String(localized: "No copy is saved on this Mac yet.", bundle: #bundle)
        case .http: String(localized: "The server isn’t answering right now. Try again later.", bundle: #bundle)
        case .tooLarge: String(localized: "The server sent more data than expected.", bundle: #bundle)
        case .notHTTP: String(localized: "The server sent an answer Hoppery can’t read.", bundle: #bundle)
        case .notModifiedButUnreadable: String(localized: "The copy saved on this Mac couldn’t be read.",
                                               bundle: #bundle)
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

    private struct MemoryEntry: Sendable {
        var meta: ResourceMeta
        /// Always the `Value` type of the resource stored under the key.
        var value: any Sendable
    }

    private let memory = Mutex<[String: MemoryEntry]>([:])
    private let inFlight = Mutex<[String: Task<any Sendable, any Error>]>([:])
    /// Network fetches by resource key, shared across policies: a `.reload` and a `.preferCache` that both reach
    /// the network download, transform and write the same index once.
    private let fetches = Mutex<[String: Task<any Sendable, any Error>]>([:])
    /// Callers waiting on a load or download of a resource key that another caller started.
    private let joined = Mutex<[String: Int]>([:])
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
        let value = try await isOwner ? task.value : awaitJoined(task, key: resource.key)
        guard let typed = value as? Value else { throw CatalogFetchError.notCached }
        return typed
    }

    /// How many callers now wait on a load or download of `key` that another caller started.
    func joinedCallers(_ key: String) -> Int {
        joined.withLock { $0[key] ?? 0 }
    }

    private func awaitJoined(_ task: Task<any Sendable, any Error>, key: String) async throws -> any Sendable {
        joined.withLock { $0[key, default: 0] += 1 }
        defer { joined.withLock { $0[key] = $0[key].flatMap { $0 > 1 ? $0 - 1 : nil } } }
        return try await task.value
    }

    /// Validators and fetch date of the cached copy, if any.
    private func cachedMeta(_ key: String) -> ResourceMeta? {
        memory.withLock { $0[key]?.meta } ?? store.meta(key)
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
        let (task, isOwner) = fetches.withLock { tasks -> (Task<any Sendable, any Error>, Bool) in
            if let running = tasks[key] { return (running, false) }
            let task = Task<any Sendable, any Error> {
                defer { _ = self.fetches.withLock { $0.removeValue(forKey: key) } }
                return try await self.fetch(resource, validators: validators)
            }
            tasks[key] = task
            return (task, true)
        }
        let shared = try await isOwner ? task.value : awaitJoined(task, key: key)
        guard let value = shared as? Value else { throw CatalogFetchError.notCached }
        return value
    }

    private func fetch<Value>(_ resource: CachedResource<Value>, validators: ResourceMeta?) async throws -> Value {
        var request = Self.request(resource.url, timeout: resource.timeout)
        if let etag = validators?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let modified = validators?.lastModified { request.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CatalogFetchError.notHTTP }

        if http.statusCode == 304, var meta = validators {
            guard let value: Value = cachedValue(resource.key) else { throw CatalogFetchError.notModifiedButUnreadable }
            meta.fetchedAt = .now
            if let etag = http.value(forHTTPHeaderField: "ETag") { meta.etag = etag }
            store.writeMeta(resource.key, meta: meta)
            memory.withLock { $0[resource.key] = MemoryEntry(meta: meta, value: value) }
            return value
        }
        guard (200..<300).contains(http.statusCode) else { throw CatalogFetchError.http(http.statusCode, resource.url) }

        let value = try resource.transform(data)
        let meta = ResourceMeta(
            url: resource.url,
            etag: http.value(forHTTPHeaderField: "ETag"),
            lastModified: http.value(forHTTPHeaderField: "Last-Modified"),
            fetchedAt: .now
        )
        do {
            try store.write(resource.key, meta: meta, payload: try PayloadCodec.encode(value))
        } catch {
            catalogLog.error("Couldn't cache \(resource.key, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        memory.withLock { $0[resource.key] = MemoryEntry(meta: meta, value: value) }
        return value
    }

    private func memoryHas(_ key: String) -> Bool {
        memory.withLock { $0[key] != nil }
    }

    private func cachedValue<Value: Codable & Sendable>(_ key: String) -> Value? {
        if let entry = memory.withLock({ $0[key] }), let value = entry.value as? Value { return value }
        guard let meta = store.meta(key), let data = store.payload(key) else { return nil }
        do {
            let value = try PayloadCodec.decode(Value.self, from: data)
            memory.withLock { $0[key] = MemoryEntry(meta: meta, value: value) }
            return value
        } catch {
            catalogLog.error("Discarding unreadable cache \(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
            store.remove(key)
            return nil
        }
    }

    // MARK: Plain requests

    static func request(_ url: URL, timeout: TimeInterval, userAgent: String = UserAgent.hoppery,
                        accept: String = "application/json") -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }

    /// Downloads at most `maxBytes`, streaming so a huge or endless body is never buffered: with `truncate` the first
    /// `maxBytes`, otherwise it throws `.tooLarge`. The whole download, redirects included, ends after `deadline`.
    static func fetchLimited(_ request: URLRequest, maxBytes: Int, deadline: TimeInterval, truncate: Bool = false,
                             session: URLSession,
                             delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, HTTPURLResponse) {
        try await withDeadline(deadline) {
            try await stream(request, maxBytes: maxBytes, truncate: truncate, session: session, delegate: delegate)
        }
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

/// Follows at most `maxHops` redirects, each to https:// (or http:// with `allowsHTTP`), and to this Mac or the local
/// network (`URL.isLocalHost`) only when the request started there. Any other redirect ends the request with its 3xx
/// response, which `fetchLimited` reports as `CatalogFetchError.http`.
final class RedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    let maxHops: Int
    let allowsHTTP: Bool
    private let hops = Mutex(0)

    init(maxHops: Int, allowsHTTP: Bool = false) {
        self.maxHops = maxHops
        self.allowsHTTP = allowsHTTP
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        let hop = hops.withLock { count -> Int in
            count += 1
            return count
        }
        guard hop <= maxHops, let url = request.url, allowsHTTP ? url.isWebURL : url.isSecureWebURL else { return nil }
        if url.isLocalHost, task.originalRequest?.url?.isLocalHost != true { return nil }
        return request
    }
}
