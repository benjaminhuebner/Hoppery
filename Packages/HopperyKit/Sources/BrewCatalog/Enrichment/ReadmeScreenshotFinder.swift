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
}
