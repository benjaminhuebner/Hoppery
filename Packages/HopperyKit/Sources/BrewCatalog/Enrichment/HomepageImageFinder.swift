//
//  HomepageImageFinder.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.09.26.
//

import BrewCore
import Foundation

/// Finds screenshots on an app's homepage: images on the page named or described as screenshots
/// (`<img src="screenshot-1.png">`, `alt="The main window"`), else its wide social image (`og:image` /
/// `twitter:image`).
///
/// Page images count when they pass the README screenshot rules (`ScreenshotHeuristics`). Social images are often
/// logos or phone shots, so one only counts when it is at least 1000 px wide, landscape (1.3–2.2), not the page's
/// icon and not named like a logo, icon, avatar or badge.
struct HomepageImageFinder: Sendable {
    enum Finding: Sendable, Equatable {
        /// Images on the page named or described as screenshots.
        case screenshots([URL])
        /// The page's social image: a share card, often a logo with a slogan.
        case socialImage(URL)
        /// The page was read and has no acceptable image (also for 4xx and non-HTML responses).
        case missing
        /// The page or an image couldn't be fetched (offline, timeout, 429, 5xx): try again later.
        case unavailable
    }

    let session: URLSession
    static let maxHTMLBytes = 1024 * 1024
    /// Enough of the file for ImageIO to read the pixel size (PNG IHDR, JPEG SOF after EXIF/ICC, HEIC ispe).
    static let imageProbeBytes = 256 * 1024
    /// Pages often repeat one image under several tags; only the first few distinct ones are checked.
    static let maxCandidates = 3
    /// Page images checked at most, and screenshots taken from a page at most.
    static let maxPageProbes = 6
    static let maxPageScreenshots = 4
    /// Words in an image's address, alt text, class or id that say it shows the app.
    private static let screenshotWords: Set<String> = [
        "screenshot", "screenshots", "screen", "screens", "screencap", "preview", "window", "interface", "ui",
        "app", "mockup", "showcase", "hero", "demo", "main",
    ]

    /// The homepage's screenshots, else its social image.
    func find(homepage: URL, excluding excluded: Set<URL>) async -> Finding {
        // A homepage on this Mac or the local network isn't fetched: it would reach the user's own devices and make
        // macOS ask for local network access.
        guard homepage.isWebURL, !homepage.isLocalHost else { return .missing }
        let request = CatalogHTTPClient.request(homepage, timeout: 15, userAgent: UserAgent.browser,
                                                accept: "text/html,application/xhtml+xml")
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: Self.maxHTMLBytes, deadline: 30, truncate: true, session: session,
                delegate: RedirectPolicy(maxHops: 10, allowsHTTP: true))
        } catch {
            return CatalogFetchError.isTransient(error) ? .unavailable : .missing
        }
        if let type = response.value(forHTTPHeaderField: "Content-Type"), !type.lowercased().contains("html") {
            return .missing
        }
        let base = response.url ?? homepage
        let html = String(decoding: data, as: UTF8.self)
        let page = HTMLHead.parse(html)

        var skip = excluded
        for href in page.iconLinks {
            if let url = URL(string: href, relativeTo: base)?.absoluteURL { skip.insert(url) }
        }
        var couldNotCheck = false

        // Images on the page named or described as screenshots, in page order.
        var pageShots: [URL] = []
        var digests = Set<String>()
        let pageCandidates = ReadmeImages.candidates(in: html, base: base)
            .filter { candidate in
                !skip.contains(candidate.url) && candidate.isWorthProbing && Self.looksLikeScreenshot(candidate)
            }
            .prefix(Self.maxPageProbes)
        for candidate in pageCandidates where pageShots.count < Self.maxPageScreenshots {
            switch await probe(candidate.url) {
            case .some(let info?) where ScreenshotHeuristics.isReadmeScreenshot(info.info):
                if digests.insert(info.digest).inserted { pageShots.append(candidate.url) }
            case .some:
                continue
            case nil:
                couldNotCheck = true
            }
        }
        if !pageShots.isEmpty { return .screenshots(pageShots) }

        var seen = Set<URL>()
        for candidate in page.imageCandidates {
            guard seen.count < Self.maxCandidates else { break }
            // GitHub's auto-generated repository cards are text on white, not app imagery. Logo-like names are
            // skipped without a download.
            guard let url = URL(string: candidate, relativeTo: base)?.absoluteURL, url.isSecureWebURL, !url.isLocalHost,
                  !skip.contains(url), url.host()?.lowercased() != "opengraph.githubassets.com",
                  !Self.isLikelyLogo(url), seen.insert(url).inserted else { continue }
            switch await probe(url) {
            case .some(let info?) where Self.isAcceptable(width: info.info.width, height: info.info.height):
                return .socialImage(url)
            case .some:
                continue
            case nil:
                couldNotCheck = true
            }
        }
        return couldNotCheck ? .unavailable : .missing
    }

    /// An image on the page whose address, alt text, class or id says it shows the app.
    private static func looksLikeScreenshot(_ candidate: ReadmeImages.Candidate) -> Bool {
        let words = ScreenshotHeuristics.pathWords(candidate.url.path(percentEncoded: false) + " " + candidate.hint)
        return words.contains(where: screenshotWords.contains)
    }

    private struct ProbedImage {
        var info: ScreenshotHeuristics.ImageInfo
        var digest: String
    }

    /// The image's type and size from the start of the file. `.some(nil)` when it isn't an image, nil when it
    /// couldn't be fetched for a transient reason.
    private func probe(_ url: URL) async -> ProbedImage?? {
        let request = CatalogHTTPClient.request(url, timeout: 20, userAgent: UserAgent.browser, accept: "image/*")
        // Only the start of the file: the pixel size is in the header, and the carousel downloads the full image later.
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: Self.imageProbeBytes, deadline: 20, truncate: true, session: session,
                delegate: RedirectPolicy(maxHops: 10, allowsHTTP: true))
        } catch {
            return CatalogFetchError.isTransient(error) ? nil : .some(nil)
        }
        guard let info = ScreenshotHeuristics.imageInfo(of: data) else { return .some(nil) }
        return .some(ProbedImage(info: info, digest: "\(data.sha256Hex):\(response.expectedContentLength)"))
    }

    /// Named like a logo, icon, avatar or badge, an SVG, or served by an avatar or badge host.
    static func isLikelyLogo(_ url: URL) -> Bool {
        ScreenshotHeuristics.isLikelyDecoration(url, words: ScreenshotHeuristics.logoWords)
    }

    static func isAcceptable(width: Int, height: Int) -> Bool {
        guard width >= 1000, height > 0 else { return false }
        let aspect = Double(width) / Double(height)
        return aspect >= 1.3 && aspect <= 2.2
    }
}
