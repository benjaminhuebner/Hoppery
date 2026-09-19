//
//  ReadmeScreenshotFinder.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.09.26.
//

import BrewCore
import Foundation

/// Finds app screenshots in a GitHub repository's README.
///
/// The README is read from GitHub's raw host; only when `README.md` doesn't exist is the API asked for the README
/// under another name. Image references are filtered by URL first (badges, logos, icons, banners, SVG), then the
/// first bytes of each remaining image are probed, a few at a time, and only landscape screenshots are kept.
/// Results are cached on disk for 24 hours per repository.
struct ReadmeScreenshotFinder: Sendable {
    enum Outcome: Sendable, Equatable {
        /// The README was read (or there is none). `complete` is false when some images couldn't be checked
        /// (offline, 429, 5xx) and nothing was found, so the result should be retried later.
        case found([URL], complete: Bool)
        /// The README couldn't be fetched: try again later.
        case unavailable
    }

    let session: URLSession
    let github: GitHubClient
    let directory: URL

    static let ttl: TimeInterval = 24 * 3600
    static let maxReadmeBytes = 512 * 1024
    /// Enough of the file for ImageIO to read type and pixel size (PNG IHDR, JPEG SOF after EXIF/ICC, WebP, GIF).
    static let imageProbeBytes = 256 * 1024
    /// Larger files (long GIF recordings) would make the carousel slow; they're skipped when the size is announced.
    static let maxImageBytes = 10 * 1024 * 1024
    /// Images probed per README at most, `concurrency` at a time, in document order.
    static let maxProbes = 12
    static let concurrency = 4
    static let maxScreenshots = 6

    // MARK: README

    /// The raw `README.md` download, made alongside the other enrichment lookups.
    func fetchRawReadme(_ repository: GitHubRepository) async -> Readme {
        guard let url = repository.rawReadmeURL else { return .missing }
        let request = CatalogHTTPClient.request(url, timeout: 15, accept: "text/markdown, text/plain, */*")
        do {
            let (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: Self.maxReadmeBytes, deadline: 30, truncate: true, session: session)
            // A renamed repository redirects; its relative image paths belong to the final location.
            return .found(text: String(decoding: data, as: UTF8.self), base: response.url ?? url)
        } catch {
            return CatalogFetchError.isTransient(error) ? .unavailable : .missing
        }
    }

    /// The README text: the raw `README.md` when there was one, else, for a repository that exists, the README under
    /// another name through the API (`repositoryStatus` is the outcome of the GitHub repository lookup, so a deleted
    /// repository costs no extra API request).
    func resolveReadme(_ readme: Readme, for repository: GitHubRepository,
                       repositoryStatus: GitHubClient.Outcome?) async -> Readme {
        guard case .missing = readme else { return readme }
        switch repositoryStatus {
        case .found?:
            return await github.readme(for: repository, maxBytes: Self.maxReadmeBytes)
        case .missing?:
            return .missing
        case .unavailable?, nil:
            return .unavailable
        }
    }

    /// Screenshots from the README (already resolved with `resolveReadme`).
    func screenshots(for repository: GitHubRepository, readme: Readme) async -> Outcome {
        switch readme {
        case .found(let text, let base):
            let candidates = ReadmeImages.candidates(in: text, base: base).filter(\.isWorthProbing).prefix(Self.maxProbes)
            let probed = await probe(Array(candidates))
            // Something good was found: retrying for the images that couldn't be checked isn't worth the requests.
            return finish(.found(probed.urls, complete: probed.complete || !probed.urls.isEmpty), for: repository)
        case .missing:
            return finish(.found([], complete: true), for: repository)
        case .unavailable:
            return .unavailable
        }
    }

    /// Screenshots kept in the repository without being shown in its README: a `screenshots` folder, fastlane's
    /// screenshots, images in the docs or the website named like screenshots (`RepositoryScreenshots`). One API
    /// request for the file list, then the same check as README images. Cached for a day like those.
    func repositoryScreenshots(for repository: GitHubRepository) async -> Outcome {
        if let cached = cached(repository, kind: "tree") { return .found(cached, complete: true) }
        switch await github.tree(for: repository) {
        case .found(let entries):
            let candidates = RepositoryScreenshots.candidates(in: entries)
                .compactMap(repository.rawFileURL)
                .map { ReadmeImages.Candidate(url: $0) }
            let probed = await probe(Array(candidates.prefix(Self.maxProbes)))
            let outcome = Outcome.found(probed.urls, complete: probed.complete || !probed.urls.isEmpty)
            if case .found(let urls, true) = outcome, !Task.isCancelled { store(urls, for: repository, kind: "tree") }
            return outcome
        case .missing:
            return .found([], complete: true)
        case .unavailable:
            return .unavailable
        }
    }

    private func finish(_ outcome: Outcome, for repository: GitHubRepository) -> Outcome {
        if case .found(let urls, true) = outcome, !Task.isCancelled { store(urls, for: repository) }
        return outcome
    }

    // MARK: Probing

    private enum Probe: Sendable {
        case screenshot(digest: String)
        case rejected
        case unavailable
    }

    private func probe(_ candidates: [ReadmeImages.Candidate]) async -> (urls: [URL], complete: Bool) {
        var accepted: [URL] = []
        var digests = Set<String>()
        var complete = true
        var start = 0
        while start < candidates.count, accepted.count < Self.maxScreenshots, !Task.isCancelled {
            // Never more downloads at once than screenshots still missing.
            let width = max(1, min(Self.concurrency, Self.maxScreenshots - accepted.count))
            let batch = Array(candidates[start..<min(start + width, candidates.count)])
            start += batch.count
            let results = await withTaskGroup(of: (Int, Probe).self) { group in
                for (index, candidate) in batch.enumerated() {
                    group.addTask { (index, await probe(candidate.url)) }
                }
                var results = [Probe](repeating: .unavailable, count: batch.count)
                for await (index, result) in group { results[index] = result }
                return results
            }
            for (candidate, result) in zip(batch, results) {
                switch result {
                case .screenshot(let digest):
                    // The same picture linked twice (raw URL and blob page, light and dark copies) counts once.
                    guard accepted.count < Self.maxScreenshots, digests.insert(digest).inserted else { continue }
                    accepted.append(candidate.url)
                case .rejected:
                    continue
                case .unavailable:
                    complete = false
                }
            }
        }
        if Task.isCancelled { complete = false }
        return (accepted, complete)
    }

    /// Downloads the first `imageProbeBytes` of the image and checks its type and pixel size.
    private func probe(_ url: URL) async -> Probe {
        // Same request shape as the artwork service, which later downloads the full image for the carousel.
        let request = CatalogHTTPClient.request(url, timeout: 20, accept: "image/*")
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: Self.imageProbeBytes, deadline: 20, truncate: true, session: session,
                delegate: RedirectPolicy(maxHops: 10, allowsHTTP: true))
        } catch {
            return CatalogFetchError.isTransient(error) ? .unavailable : .rejected
        }
        if response.expectedContentLength > Int64(Self.maxImageBytes) { return .rejected }
        guard let info = ScreenshotHeuristics.imageInfo(of: data), ScreenshotHeuristics.isReadmeScreenshot(info) else {
            return .rejected
        }
        // The whole probe plus the announced length: screenshots made from one template (same window chrome or
        // header band) can share their first tens of kilobytes without being the same picture.
        return .screenshot(digest: "\(data.sha256Hex):\(response.expectedContentLength)")
    }

    // MARK: Disk cache

    private struct CacheEntry: Codable {
        var fetchedAt: Date
        var screenshots: [URL]
    }

    private func fileURL(_ repository: GitHubRepository, kind: String) -> URL {
        directory.appending(path: "\(kind)-\(repository.key.sha256Hex.prefix(32)).json")
    }

    /// The screenshots found within the last 24 hours (empty when there were none), or nil. `kind` "readme" for the
    /// README's images, "tree" for the repository's files.
    func cached(_ repository: GitHubRepository, kind: String = "readme") -> [URL]? {
        guard let data = try? Data(contentsOf: fileURL(repository, kind: kind)),
              let entry = try? PayloadCodec.decode(CacheEntry.self, from: data),
              Date.now.timeIntervalSince(entry.fetchedAt) < Self.ttl else { return nil }
        return entry.screenshots
    }

    private func store(_ screenshots: [URL], for repository: GitHubRepository, kind: String = "readme") {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? PayloadCodec.encode(CacheEntry(fetchedAt: .now, screenshots: screenshots)) else { return }
        try? data.write(to: fileURL(repository, kind: kind), options: .atomic)
    }
}
