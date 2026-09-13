//
//  DownloadSizeProbe.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.09.26.
//

import BrewCore
import Foundation

/// How large a cask's download is, asked of the server it comes from, for casks the catalog has no size for.
///
/// A HEAD request with `Accept-Encoding: identity`; without a usable Content-Length, a GET for the first byte whose
/// Content-Range names the total. Each request ends once its headers are in. https only, redirects included, never
/// to this Mac or the local network, no cookies, at most `deadline` seconds in all. An HTML page or a size outside
/// `plausibleSizes` counts as unknown.
///
/// Answers are kept per address in memory and on disk: a size for a week (cask addresses usually name the version),
/// "unknown" for a day, a failure in memory for two minutes only.
struct DownloadSizeProbe: Sendable {
    enum Outcome: Sendable, Hashable {
        case size(Int64)
        /// The server answered, but not with the size of a file.
        case unknown
        /// No answer: offline, too slow, rate-limited or a server error.
        case unavailable

        var bytes: Int64? {
            if case .size(let bytes) = self { bytes } else { nil }
        }
    }

    let session: URLSession
    /// Where answers are kept, one small file per address.
    let directory: URL
    /// Seconds for the whole probe: both requests and their redirects.
    var deadline: TimeInterval = Self.defaultDeadline
    let probes = SharedTasks<URL, Outcome>()
    let memory = ExpiringMemory<URL, Outcome>()

    static let defaultDeadline: TimeInterval = 8
    static let sizeTTL: TimeInterval = 7 * 24 * 3600
    static let unknownTTL: TimeInterval = 24 * 3600
    static let unavailableTTL: TimeInterval = 120
    /// Below 100 KB is an error page or a stub, above 50 GB not an app's download.
    static let plausibleSizes: ClosedRange<Int64> = 100_000...50_000_000_000
    /// Download links often pass through a mirror and a CDN or two.
    static let maxRedirects = 10

    private struct CacheEntry: Codable {
        var url: URL
        var fetchedAt: Date
        /// Nil: the server answered without a usable size.
        var sizeBytes: Int64?
    }

    /// The size in bytes of the file at `url`, or nil when it can't be told.
    @concurrent
    func size(of url: URL) async -> Int64? {
        guard url.isSecureWebURL, !url.isLocalHost else { return nil }
        if let cached = cached(url) { return cached.bytes }
        let outcome = await probes.run(url) {
            // A probe that finished while this one waited already answered.
            if let cached = cached(url) { return cached }
            return await probe(url)
        }
        return outcome.bytes
    }

    /// Forgets the answers kept in memory; Clear Cache removes the disk copies.
    func clearMemory() {
        memory.removeAll()
    }

    private func probe(_ url: URL) async -> Outcome {
        let session = session
        let outcome: Outcome
        do {
            outcome = try await withDeadline(deadline) { try await Self.ask(url, session: session) }
        } catch {
            outcome = .unavailable
        }
        // A probe nobody waits for anymore (the page was closed) isn't kept.
        guard !Task.isCancelled else { return outcome }
        store(outcome, for: url)
        return outcome
    }

    // MARK: Requests

    /// HEAD first; the ranged GET only when the HEAD response has no usable length.
    private static func ask(_ url: URL, session: URLSession) async throws -> Outcome {
        let head = try await responseHeaders(request(url, method: "HEAD"), session: session)
        if let outcome = verdict(head, isHead: true) { return outcome }
        var ranged = request(url, method: "GET")
        ranged.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let get = try await responseHeaders(ranged, session: session)
        return verdict(get, isHead: false) ?? .unknown
    }

    private static func request(_ url: URL, method: String) -> URLRequest {
        var request = CatalogHTTPClient.request(url, timeout: defaultDeadline, accept: "*/*")
        request.httpMethod = method
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.httpShouldHandleCookies = false
        return request
    }

    /// Sends `request` and ends it as soon as the response headers are in: the body is never read.
    private static func responseHeaders(_ request: URLRequest, session: URLSession) async throws -> HTTPURLResponse {
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectPolicy(maxHops: maxRedirects))
        bytes.task.cancel()
        guard let http = response as? HTTPURLResponse else { throw CatalogFetchError.notHTTP }
        return http
    }

    /// What one response says, or nil when it carries no usable length (after a HEAD, the ranged GET asks again).
    static func verdict(_ response: HTTPURLResponse, isHead: Bool) -> Outcome? {
        let status = response.statusCode
        // A redirect that wasn't followed: to http://, to this Mac or the local network, or one too many.
        if (300..<400).contains(status) { return .unknown }
        guard (200..<300).contains(status) else {
            // Some servers refuse HEAD (403, 405, 501) but serve the file to a GET.
            if isHead { return nil }
            return status == 429 || status >= 500 ? .unavailable : .unknown
        }
        let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if type.hasPrefix("text/html") || type.hasPrefix("application/xhtml") { return .unknown }
        guard let total = totalLength(response) else { return nil }
        return plausibleSizes.contains(total) ? .size(total) : .unknown
    }

    /// The file's length: the total of a 206's Content-Range ("bytes 0-0/1234567"), else Content-Length. Nil when the
    /// server doesn't say ("bytes 0-0/*", no header, 0), or says it of a compressed body.
    private static func totalLength(_ response: HTTPURLResponse) -> Int64? {
        if let encoding = response.value(forHTTPHeaderField: "Content-Encoding")?
            .trimmingCharacters(in: .whitespaces).lowercased(), !encoding.isEmpty, encoding != "identity" {
            return nil
        }
        let value: Substring
        if response.statusCode == 206 {
            guard let range = response.value(forHTTPHeaderField: "Content-Range"),
                  range.lowercased().hasPrefix("bytes"), let slash = range.lastIndex(of: "/") else { return nil }
            value = range[range.index(after: slash)...]
        } else {
            guard let length = response.value(forHTTPHeaderField: "Content-Length") else { return nil }
            value = Substring(length)
        }
        guard let total = Int64(value.trimmingCharacters(in: .whitespaces)), total > 0 else { return nil }
        return total
    }

    // MARK: Cache

    private static func lifetime(of outcome: Outcome) -> TimeInterval {
        switch outcome {
        case .size: sizeTTL
        case .unknown: unknownTTL
        case .unavailable: unavailableTTL
        }
    }

    private func fileURL(_ url: URL) -> URL {
        directory.appending(path: url.absoluteString.sha256Hex.prefix(32) + ".json")
    }

    private func cached(_ url: URL) -> Outcome? {
        if let outcome = memory.value(url) { return outcome }
        guard let data = try? Data(contentsOf: fileURL(url)),
              let entry = try? PayloadCodec.decode(CacheEntry.self, from: data), entry.url == url else { return nil }
        let outcome: Outcome = entry.sizeBytes.map { .size($0) } ?? .unknown
        let expires = entry.fetchedAt.addingTimeInterval(Self.lifetime(of: outcome))
        guard expires > .now else { return nil }
        memory.set(outcome, for: url, until: expires)
        return outcome
    }

    /// Keeps an answer in memory, and on disk unless the server didn't answer.
    private func store(_ outcome: Outcome, for url: URL) {
        let now = Date.now
        memory.set(outcome, for: url, until: now.addingTimeInterval(Self.lifetime(of: outcome)))
        guard outcome != .unavailable else { return }
        let entry = CacheEntry(url: url, fetchedAt: now, sizeBytes: outcome.bytes)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? PayloadCodec.encode(entry) else { return }
        try? data.write(to: fileURL(url), options: .atomic)
    }
}
