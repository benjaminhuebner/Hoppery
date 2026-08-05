//
//  IconFinder.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.08.26.
//

import BrewCore
import Foundation
import UniformTypeIdentifiers

/// Finds the icon a Mac app shows on its own pages (`ArtworkRequest.iconPages`), for tap packages the catalog has
/// no icon for.
///
/// - A GitHub repository: the images its `README.md` shows as the icon or logo, read from the raw host, which
///   doesn't count against the API limit.
/// - Any other page: its `apple-touch-icon`. Never the favicon (too small) or the social image (a share card).
///
/// It names addresses only; `LiveArtworkService` downloads them and takes the first square picture (`isIcon`).
struct IconFinder: Sendable {
    let session: URLSession

    enum Finding: Equatable, Sendable {
        /// Image addresses that may be the icon, best first; empty when the page shows none.
        case candidates([URL])
        /// The page couldn't be fetched for a passing reason (offline, timeout, 429, 5xx): try again later.
        case unavailable
    }

    private static let maxReadmeBytes = 512 * 1024
    private static let maxHTMLBytes = 512 * 1024
    private static let iconTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.webP.identifier, UTType.icns.identifier,
    ]

    /// Whether `data` can stand for an app: PNG, JPEG, WebP or ICNS, square within 10 % and at least 120 px (the
    /// smallest touch icon).
    static func isIcon(_ data: Data) -> Bool {
        guard let info = ScreenshotHeuristics.imageInfo(of: data), iconTypes.contains(info.type),
              min(info.width, info.height) >= 120 else { return false }
        return (0.9...1.1).contains(Double(info.width) / Double(info.height))
    }

    /// What one page shows: a GitHub repository's README, or any other page's head.
    func candidates(on page: URL) async -> Finding {
        if let repository = GitHubRepository(url: page) { return await readmeIcons(of: repository) }
        return await touchIcons(of: page)
    }

    private func readmeIcons(of repository: GitHubRepository) async -> Finding {
        guard let url = repository.rawReadmeURL else { return .candidates([]) }
        let request = CatalogHTTPClient.request(url, timeout: 15, accept: "text/markdown, text/plain, */*")
        do {
            let (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: Self.maxReadmeBytes, deadline: 30, truncate: true, session: session)
            // A renamed repository redirects; its relative image paths belong to the final location.
            return .candidates(ReadmeImages.iconCandidates(in: String(decoding: data, as: UTF8.self),
                                                           base: response.url ?? url))
        } catch {
            return CatalogFetchError.isTransient(error) ? .unavailable : .candidates([])
        }
    }

    private func touchIcons(of page: URL) async -> Finding {
        // Pages on this Mac or the local network are never fetched.
        guard page.isWebURL, !page.isLocalHost else { return .candidates([]) }
        let request = CatalogHTTPClient.request(page, timeout: 15, userAgent: UserAgent.browser,
                                                accept: "text/html,application/xhtml+xml")
        do {
            let (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: Self.maxHTMLBytes, deadline: 30, truncate: true, session: session,
                delegate: RedirectPolicy(maxHops: 10, allowsHTTP: true))
            if let type = response.value(forHTTPHeaderField: "Content-Type"), !type.lowercased().contains("html") {
                return .candidates([])
            }
            let base = response.url ?? page
            let icons = HTMLHead.parse(String(decoding: data, as: UTF8.self)).touchIcons.compactMap { href -> URL? in
                guard let url = URL(string: href, relativeTo: base)?.absoluteURL, url.isSecureWebURL, !url.isLocalHost
                else { return nil }
                return url
            }
            return .candidates(icons)
        } catch {
            return CatalogFetchError.isTransient(error) ? .unavailable : .candidates([])
        }
    }
}
