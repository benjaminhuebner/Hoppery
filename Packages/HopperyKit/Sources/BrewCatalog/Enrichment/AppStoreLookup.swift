//
//  AppStoreLookup.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.09.26.
//

import BrewCore
import Foundation
import Synchronization

/// A Mac App Store listing found by bundle id (iTunes Lookup API).
struct AppStoreListing: Codable, Sendable, Hashable {
    var name: String?
    var description: String?
    var developer: String?
    var storeURL: URL?
    var artworkURL: URL?
    var screenshots: [URL]
    var sizeBytes: Int64?
}

/// Looks up Mac App Store listings by bundle id. Requests made within a short window are batched into one call
/// (the endpoint accepts comma-separated ids), results — including misses — are cached on disk for a day,
/// and only `kind == "mac-software"` results are accepted (the endpoint ignores `entity` and returns iOS apps).
actor AppStoreLookup {
    /// The answer to one lookup.
    struct Lookup: Sendable {
        /// The listing, or nil when the app isn't on the Mac App Store. When `isAvailable` is false this is the last
        /// known (stale) result, if any.
        var listing: AppStoreListing?
        /// False when iTunes couldn't be asked (offline, rate limited, server error), so a nil `listing` doesn't
        /// mean "not on the App Store".
        var isAvailable: Bool
    }

    private struct Entry: Codable {
        var listing: AppStoreListing?
        var fetchedAt: Date
    }

    private let directory: URL
    private let session: URLSession
    /// The storefront asked first, read at every request.
    private let storefront: @Sendable () -> String
    private let ttl: TimeInterval = 24 * 3600
    private let batchWindow: Duration = .milliseconds(250)
    private let maxBatch = 100

    private var memory: [String: Entry] = [:]
    private var loadedDisk = false
    private var pending: [String: [CheckedContinuation<Lookup, Never>]] = [:]
    private var batchScheduled = false

    /// The API allows roughly 20 calls a minute per IP; after a 403/429 every lookup on the same session backs off.
    /// Shared across instances because the artwork and catalog services each have their own lookup (both on
    /// `URLSession.brewCatalog` in the app); per session so unrelated sessions (tests) don't block each other.
    private struct Backoff {
        /// Weak, and compared by identity: a new session can reuse a released one's address.
        weak var session: URLSession?
        var until: Date
    }

    private static let backoffs = Mutex<[ObjectIdentifier: Backoff]>([:])

    init(directory: URL, session: URLSession,
         storefront: @escaping @Sendable () -> String = { AppStoreLookup.storefront() }) {
        self.directory = directory
        self.session = session
        self.storefront = storefront
    }

    private var isBlocked: Bool {
        let session = session
        return Self.backoffs.withLock { backoffs in
            guard let entry = backoffs[ObjectIdentifier(session)], entry.session === session else { return false }
            return entry.until > .now
        }
    }

    private func block(for interval: TimeInterval) {
        let session = session
        let until = Date.now.addingTimeInterval(interval)
        Self.backoffs.withLock { backoffs in
            backoffs = backoffs.filter { $0.value.session != nil && $0.value.until > .now }
            let current = backoffs[ObjectIdentifier(session)].flatMap { $0.session === session ? $0.until : nil }
            backoffs[ObjectIdentifier(session)] = Backoff(session: session, until: max(current ?? .distantPast, until))
        }
    }

    func lookup(bundleID: String) async -> Lookup {
        let key = bundleID.lowercased()
        loadDiskIfNeeded()
        if let entry = memory[key], Date.now.timeIntervalSince(entry.fetchedAt) < ttl {
            return Lookup(listing: entry.listing, isAvailable: true)
        }
        guard !isBlocked else { return Lookup(listing: memory[key]?.listing, isAvailable: false) }
        return await withCheckedContinuation { continuation in
            pending[key, default: []].append(continuation)
            scheduleBatch()
        }
    }

    private func scheduleBatch() {
        guard !batchScheduled else { return }
        batchScheduled = true
        Task {
            try? await Task.sleep(for: batchWindow)
            await runBatch()
        }
    }

    private func runBatch() async {
        batchScheduled = false
        let keys = Array(pending.keys.prefix(maxBatch))
        guard !keys.isEmpty else { return }
        var waiters: [String: [CheckedContinuation<Lookup, Never>]] = [:]
        for key in keys { waiters[key] = pending.removeValue(forKey: key) }
        if !pending.isEmpty { scheduleBatch() }

        let results = await fetch(keys, country: storefront())
        let now = Date.now
        for key in keys {
            let lookup: Lookup
            if let results {
                lookup = Lookup(listing: results[key], isAvailable: true)
                memory[key] = Entry(listing: results[key], fetchedAt: now)
            } else {
                lookup = Lookup(listing: memory[key]?.listing, isAvailable: false)
            }
            for waiter in waiters[key] ?? [] { waiter.resume(returning: lookup) }
        }
        if results != nil { saveDisk() }
    }

    /// Nil on network failure (so misses aren't cached when the request didn't happen).
    private func fetch(_ bundleIDs: [String], country: String) async -> [String: AppStoreListing]? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
            URLQueryItem(name: "country", value: country),
        ]
        guard let url = components?.url else { return nil }
        do {
            let (data, response) = try await session.data(for: CatalogHTTPClient.request(url, timeout: 20))
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 403 || http.statusCode == 429 {
                block(for: 120)
                return nil
            }
            // Storefronts Apple doesn't have (e.g. AQ) are rejected with 400; ask the US store instead.
            if http.statusCode == 400, country != "us" { return await fetch(bundleIDs, country: "us") }
            guard (200..<300).contains(http.statusCode) else { return nil }
            return Self.parse(data)
        } catch {
            return nil
        }
    }

    /// The iTunes storefront for `locale`: its two-letter country code, lower-cased. Regions that aren't countries
    /// (World "001", Europe "150", Latin America "419") make iTunes answer 400, so they fall back to "us".
    static func storefront(for locale: Locale = .current) -> String {
        let id = locale.region?.identifier ?? ""
        return id.count == 2 && id.allSatisfy { $0.isASCII && $0.isLetter } ? id.lowercased() : "us"
    }

    static func parse(_ data: Data) -> [String: AppStoreListing] {
        struct Response: Decodable { var results: [Lenient<Result>] }
        struct Result: Decodable {
            var kind: String?
            var bundleId: String?
            var trackName: String?
            var description: String?
            var sellerName: String?
            var artistName: String?
            var trackViewUrl: String?
            var artworkUrl512: String?
            var screenshotUrls: [String]?
            var fileSizeBytes: StringOrNumber?
        }
        guard let response = try? JSONDecoder.brew.decode(Response.self, from: data) else { return [:] }
        var out: [String: AppStoreListing] = [:]
        for case let result? in response.results.map(\.value) where result.kind == "mac-software" {
            guard let bundleID = result.bundleId?.nonBlank else { continue }
            out[bundleID.lowercased()] = AppStoreListing(
                name: result.trackName,
                description: result.description?.nonBlank,
                developer: result.sellerName?.nonBlank ?? result.artistName?.nonBlank,
                storeURL: URL(lenient: result.trackViewUrl),
                artworkURL: URL(lenient: result.artworkUrl512),
                screenshots: (result.screenshotUrls ?? []).compactMap { URL(lenient: resized($0, to: "2880x1800bb.jpg")) },
                sizeBytes: result.fileSizeBytes?.int64
            )
        }
        return out
    }

    /// mzstatic image URLs end in `<w>x<h>bb.<ext>`; the CDN renders any size we ask for.
    static func resized(_ string: String, to suffix: String) -> String {
        guard let slash = string.lastIndex(of: "/") else { return string }
        let last = string[string.index(after: slash)...]
        guard last.range(of: #"^\d+x\d+[a-z]*\.(png|jpg|jpeg|webp)$"#, options: .regularExpression) != nil else { return string }
        return String(string[...slash]) + suffix
    }

    // MARK: Disk

    private var fileURL: URL { directory.appending(path: "lookups.json") }

    private func loadDiskIfNeeded() {
        guard !loadedDisk else { return }
        loadedDisk = true
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? PayloadCodec.decode([String: Entry].self, from: data) else { return }
        let cutoff = Date.now.addingTimeInterval(-ttl)
        memory = entries.filter { $0.value.fetchedAt > cutoff }
    }

    private func saveDisk() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cutoff = Date.now.addingTimeInterval(-ttl)
        let fresh = memory.filter { $0.value.fetchedAt > cutoff }
        guard let data = try? PayloadCodec.encode(fresh) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func clear() {
        memory.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// iTunes returns some numbers as strings ("fileSizeBytes": "12345").
struct StringOrNumber: Decodable {
    var int64: Int64?
    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let value = try? c.decode(Int64.self) {
            int64 = value
        } else if let string = try? c.decode(String.self) {
            int64 = Int64(string)
        }
    }
}
