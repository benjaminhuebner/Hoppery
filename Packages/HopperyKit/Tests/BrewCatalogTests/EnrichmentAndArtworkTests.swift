//
//  EnrichmentAndArtworkTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 20.09.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Synchronization
import Testing

@Suite("Enrichment and artwork")
struct EnrichmentAndArtworkTests {
    static let itunesJSON = #"""
    {"resultCount":2,"results":[
      {"kind":"software","bundleId":"com.spotify.client","trackName":"Spotify (iOS)"},
      {"kind":"mac-software","trackId":1527619437,"bundleId":"org.p0deje.Maccy","trackName":"Maccy","sellerName":"Alexey Rodionov",
       "description":"Clipboard manager for macOS.","trackViewUrl":"https://apps.apple.com/us/app/maccy/id1527619437",
       "artworkUrl512":"https://is1-ssl.mzstatic.com/image/thumb/Purple/v4/ab/AppIcon.png/512x512bb.png",
       "screenshotUrls":["https://is1-ssl.mzstatic.com/image/thumb/PurpleSource/v4/cd/shot1.png/800x500bb.jpg"],
       "fileSizeBytes":"5242880"}]}
    """#

    @Test func parsesMacListingsOnly() throws {
        let listings = AppStoreLookup.parse(Data(Self.itunesJSON.utf8))
        #expect(listings["com.spotify.client"] == nil, "iOS results are ignored")
        let maccy = try #require(listings["org.p0deje.maccy"])
        #expect(maccy.developer == "Alexey Rodionov")
        #expect(maccy.sizeBytes == 5_242_880)
        #expect(maccy.artworkURL?.lastPathComponent == "512x512bb.png")
        #expect(maccy.screenshots.first?.lastPathComponent == "2880x1800bb.jpg")
        #expect(maccy.storeURL?.host() == "apps.apple.com")
        #expect(AppStoreLookup.resized("https://example.com/a/b.png", to: "1x1bb.png") == "https://example.com/a/b.png")
    }

    @Test func parsesGitHubRepositories() {
        #expect(GitHubRepository(url: URL(string: "https://github.com/rxhanson/Rectangle")!) == GitHubRepository(owner: "rxhanson", name: "Rectangle"))
        #expect(GitHubRepository(url: URL(string: "https://github.com/openai/codex/releases/download/v1/x.tar.gz")!)?.name == "codex")
        #expect(GitHubRepository(url: URL(string: "https://github.com/user/repo.git")!)?.name == "repo")
        #expect(GitHubRepository(url: URL(string: "https://github.com/sponsors/someone")!) == nil)
        #expect(GitHubRepository(url: URL(string: "https://github.com/onlyowner")!) == nil)
        #expect(GitHubRepository(url: URL(string: "https://gitlab.com/a/b")!) == nil)
    }

    @Test func parsesHTMLHead() {
        let html = #"""
        <html><head><meta charset="utf-8"><link rel="apple-touch-icon" href="/icon.png">
        <meta content="https://cdn.example.com/hero.png?a=1&amp;b=2" property="og:image">
        <meta name='twitter:image' content='/twitter.png' />
        <meta property=og:title content=Example></head><body><meta property="og:image" content="/ignored.png"></body></html>
        """#
        let head = HTMLHead.parse(html)
        #expect(head.imageCandidates == ["https://cdn.example.com/hero.png?a=1&b=2", "/twitter.png"])
        #expect(head.iconLinks == ["/icon.png"])
    }

    @Test func acceptsOnlyWideImages() {
        #expect(HomepageImageFinder.isAcceptable(width: 1200, height: 630))
        #expect(!HomepageImageFinder.isAcceptable(width: 512, height: 512))
        #expect(!HomepageImageFinder.isAcceptable(width: 1800, height: 3200))
        #expect(!HomepageImageFinder.isAcceptable(width: 900, height: 500))
        #expect(!HomepageImageFinder.isAcceptable(width: 1150, height: 1000), "square-ish")
        #expect(ScreenshotHeuristics.imageInfo(of: TestImages.png(width: 40, height: 20))
                == ScreenshotHeuristics.ImageInfo(type: "public.png", width: 40, height: 20))
    }

    @Test func readsPixelSizeFromThePrefixOfALargeImage() throws {
        let large = TestImages.noisyPNG(width: 1200, height: 630)
        try #require(large.count > 1024 * 1024, "the prefix must really cut the file short")
        let info = try #require(ScreenshotHeuristics.imageInfo(of: large.prefix(64 * 1024)))
        #expect((info.width, info.height) == (1200, 630))
    }

    @Test func homepageImagesNamedLikeLogosAreRejected() {
        #expect(HomepageImageFinder.isLikelyLogo(URL(string: "https://example.com/static/logo-wide.png")!))
        #expect(HomepageImageFinder.isLikelyLogo(URL(string: "https://example.com/apple-touch-icon.png")!))
        #expect(!HomepageImageFinder.isLikelyLogo(URL(string: "https://example.com/og/social-banner.png")!),
                "a share card can still show the app")
    }

    @Test func rejectedStorefrontFallsBackToUS() async throws {
        let session = StubURLProtocol.session { request in
            guard let url = request.url, url.host() == "itunes.apple.com" else { return .notFound }
            let country = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "country" }?.value
            return country == "us" ? .json(Self.itunesJSON) : StubURLProtocol.Response(status: 400)
        }
        let lookup = AppStoreLookup(directory: temporaryDirectory(), session: session)
        let result = await lookup.lookup(bundleID: "org.p0deje.Maccy")
        #expect(result.isAvailable)
        #expect(result.listing?.name == "Maccy")
    }

    @Test func unavailableAppStoreLookupIsNotCachedAsMissing() async throws {
        let log = RequestLog()
        let itunesStatus = Mutex(429)
        let handler: StubURLProtocol.Handler = { request in
            log.record(request)
            guard request.url?.host() == "itunes.apple.com" else { return .notFound }
            let status = itunesStatus.withLock { status in
                defer { status = 200 }
                return status
            }
            return status == 200 ? .json(Self.itunesJSON) : StubURLProtocol.Response(status: status)
        }
        let directory = temporaryDirectory()
        let app = CatalogApp(id: .cask("maccy"), kind: .cask, name: "Maccy", bundleIdentifier: "org.p0deje.Maccy")
        func enrich() async -> AppEnrichment {
            // A new session and lookup each time, like a relaunch; the 429 backoff belongs to the first session.
            let session = StubURLProtocol.session(handler)
            return await EnrichmentService(
                session: session,
                appStore: AppStoreLookup(directory: directory.appending(path: "AppStore"), session: session),
                github: GitHubClient(session: session),
                directory: directory.appending(path: "Enrichment")
            ).enrichment(for: app, hints: .init())
        }

        #expect(await enrich().longDescription == nil, "rate limited")
        #expect(await enrich().longDescription == "Clipboard manager for macOS.", "asked again, not served a cached miss")
        #expect(log.all.filter { $0.url?.host() == "itunes.apple.com" }.count == 2)
    }

    @Test func gitHubStopsAtTheReserve() async {
        let log = RequestLog()
        let reset = String(Int(Date.now.timeIntervalSince1970) + 600)
        let session = StubURLProtocol.session { request in
            log.record(request)
            return .json(#"{"stargazers_count":7}"#,
                         headers: ["x-ratelimit-remaining": String(GitHubClient.reserve), "x-ratelimit-reset": reset])
        }
        let client = GitHubClient(session: session)
        guard case .found(let info, let complete) = await client.info(for: GitHubRepository(owner: "a", name: "b")) else {
            Issue.record("expected found"); return
        }
        #expect(info.stars == 7)
        #expect(!complete, "the release lookup is left for later")
        #expect(client.isBlocked)
        #expect(log.all.count == 1)
    }

    @Test func enrichmentNeverThrowsOffline() async {
        let service = LiveCatalogService(cacheDirectory: temporaryDirectory(), session: StubURLProtocol.session { _ in nil },
                                         seed: { nil })
        let app = CatalogApp(id: .cask("x"), kind: .cask, name: "X", homepage: URL(string: "https://github.com/a/b"),
                             bundleIdentifier: "com.example.x")
        #expect(await service.enrichment(for: app) == .empty)
    }

    @Test func enrichmentUsesReadmeScreenshotsAndReleaseTag() async throws {
        let log = RequestLog()
        let wide = TestImages.png(width: 1280, height: 800)
        let session = StubURLProtocol.session { request in
            log.record(request)
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("itunes.apple.com", "/lookup"): return .json(#"{"resultCount":0,"results":[]}"#)
            case ("api.github.com", "/repos/acme/clipper"):
                return .json(#"{"stargazers_count":12,"html_url":"https://github.com/acme/clipper"}"#)
            case ("api.github.com", "/repos/acme/clipper/releases"):
                return .json(#"[{"body":"Nightly.","tag_name":"v2.2.0-beta","prerelease":true,"published_at":"2026-09-13T12:00:00Z"},{"body":"Faster.","tag_name":"v2.1.0","published_at":"2026-09-09T12:00:00Z","draft":false},{"body":"First.","tag_name":"v2.0.0","published_at":"2026-08-09T12:00:00Z"}]"#)
            case ("raw.githubusercontent.com", "/acme/clipper/HEAD/README.md"):
                return StubURLProtocol.Response(body: Data("![logo](docs/logo.png)\n![Main](docs/main.png)".utf8))
            case ("raw.githubusercontent.com", "/acme/clipper/HEAD/docs/main.png"): return StubURLProtocol.Response(body: wide)
            default: return .notFound
            }
        }
        let directory = temporaryDirectory()
        let app = CatalogApp(id: .cask("clipper"), kind: .cask, name: "Clipper", homepage: URL(string: "https://github.com/acme/clipper"),
                             version: "2.1.0,421", bundleIdentifier: "com.acme.clipper")
        func service() -> EnrichmentService {
            EnrichmentService(session: session,
                              appStore: AppStoreLookup(directory: directory.appending(path: "AppStore"), session: session),
                              github: GitHubClient(session: session), directory: directory.appending(path: "Enrichment"))
        }
        let enrichment = await service().enrichment(for: app, hints: .init())
        #expect(enrichment.screenshots.map(\.lastPathComponent) == ["main.png"])
        #expect(enrichment.latestReleaseVersion == "v2.1.0", "the pre-release isn't the latest release")
        #expect(enrichment.releases.map(\.tag) == ["v2.1.0", "v2.0.0"], "the version history leaves pre-releases out")
        #expect(enrichment.releases.first?.version == "2.1.0")
        #expect(enrichment.latestReleaseMatches(app.version))
        #expect(log.count(path: "/acme/clipper/HEAD/docs/logo.png") == 0, "logos are skipped by name")
        #expect(!log.all.contains { $0.url?.host() == "github.com" }, "no homepage image lookup once the README had one")

        let before = log.all.count
        #expect(await service().enrichment(for: app, hints: .init()) == enrichment)
        #expect(log.all.count == before, "cached")
    }

    @Test func catalogScreenshotsSkipTheReadmeImages() async throws {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            return .notFound
        }
        let directory = temporaryDirectory()
        let app = CatalogApp(id: .cask("clipper"), kind: .cask, name: "Clipper", longDescription: "Curated.",
                             homepage: URL(string: "https://github.com/acme/clipper"),
                             screenshots: [URL(string: "https://cdn.example.com/curated.png")!])
        _ = await EnrichmentService(session: session,
                                    appStore: AppStoreLookup(directory: directory, session: session),
                                    github: GitHubClient(session: session), directory: directory)
            .enrichment(for: app, hints: .init())
        #expect(!log.all.contains { $0.url?.host() == "raw.githubusercontent.com" },
                "with curated screenshots and a curated description the README isn't needed")
        #expect(!log.all.contains { $0.url?.path().hasSuffix("/git/trees/HEAD") == true })
    }
}
