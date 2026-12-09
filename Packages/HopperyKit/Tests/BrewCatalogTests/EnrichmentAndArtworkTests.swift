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

    @Test func storefrontIsACountryCode() {
        #expect(AppStoreLookup.storefront(for: Locale(identifier: "en_150")) == "us", "Europe isn't a storefront")
        #expect(AppStoreLookup.storefront(for: Locale(identifier: "es_419")) == "us", "nor is Latin America")
        #expect(AppStoreLookup.storefront(for: Locale(identifier: "de_DE")) == "de")
        #expect(AppStoreLookup.storefront(for: Locale(identifier: "en")) == "us")
    }

    @Test func rejectedStorefrontFallsBackToUS() async throws {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            guard let url = request.url, url.host() == "itunes.apple.com" else { return .notFound }
            let country = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "country" }?.value
            return country == "us" ? .json(Self.itunesJSON) : StubURLProtocol.Response(status: 400)
        }
        // Antarctica: a region iTunes has no storefront for.
        let lookup = AppStoreLookup(directory: temporaryDirectory(), session: session, storefront: { "aq" })
        let result = await lookup.lookup(bundleID: "org.p0deje.Maccy")
        #expect(result.isAvailable)
        #expect(result.listing?.name == "Maccy")
        let countries = log.all.compactMap { request in
            request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.first { $0.name == "country" }?.value
        }
        #expect(countries == ["aq", "us"])
    }

    @Test func enrichmentCombinesSourcesAndCaches() async throws {
        let log = RequestLog()
        let wide = TestImages.png(width: 1200, height: 630)
        let square = TestImages.png(width: 1024, height: 1024)
        let session = StubURLProtocol.session { request in
            log.record(request)
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("itunes.apple.com", "/lookup"): return .json(#"{"resultCount":0,"results":[]}"#)
            case ("api.github.com", "/repos/acme/clipper"):
                return .json(#"{"stargazers_count":4321,"description":"Clipboard history for the Mac","html_url":"https://github.com/acme/clipper"}"#)
            case ("api.github.com", "/repos/acme/clipper/releases"):
                return .json(#"[{"body":"Fixed a crash.","tag_name":"v1","published_at":"2026-09-09T12:00:00Z","draft":false}]"#)
            case ("clipper.example.com", "/"):
                return StubURLProtocol.Response(headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(#"""
                <head><meta property="og:image" content="/logo.png"><meta property="og:image" content="https://clipper.example.com/wide.png"></head>
                """#.utf8))
            case ("clipper.example.com", "/logo.png"): return StubURLProtocol.Response(body: square)
            case ("clipper.example.com", "/wide.png"): return StubURLProtocol.Response(body: wide)
            default: return .notFound
            }
        }
        let directory = temporaryDirectory()
        let service = LiveCatalogService(cacheDirectory: directory, session: session, seed: { .none })
        let app = CatalogApp(id: .cask("clipper"), kind: .cask, name: "Clipper", summary: "Clipboard manager",
                             homepage: URL(string: "https://clipper.example.com/"), bundleIdentifier: "com.acme.clipper")
        // The GitHub repo comes from the download URL recorded during the merge.
        let input = Fixtures.input()
        let merged = CatalogMerger(input: input, sources: CatalogSources(casks: PackageIndex(packages: [
            HomebrewPackage(token: "clipper", kind: .cask, names: ["Clipper"],
                            downloadURL: URL(string: "https://github.com/acme/clipper/releases/download/v1/Clipper.dmg"),
                            artifactKinds: ["app"]),
        ], renamed: [:]))).merge()
        let download = try #require(merged.downloadURLs[.cask("clipper")])
        #expect(download == URL(string: "https://github.com/acme/clipper/releases/download/v1/Clipper.dmg"))
        let enrichment = await EnrichmentService(
            session: session,
            appStore: AppStoreLookup(directory: directory, session: session),
            github: GitHubClient(session: session),
            directory: directory.appending(path: "Enrichment")
        ).enrichment(for: app, hints: .init(downloadURL: download, appStoreID: 42))

        #expect(enrichment.githubStars == 4321)
        #expect(enrichment.githubRepository?.absoluteString == "https://github.com/acme/clipper")
        #expect(enrichment.latestReleaseNotes == "Fixed a crash.")
        #expect(enrichment.latestReleaseDate == Date(timeIntervalSince1970: 1_788_955_200))
        #expect(enrichment.longDescription == "Clipboard history for the Mac")
        #expect(enrichment.appStoreURL?.absoluteString == "https://apps.apple.com/app/id42")
        #expect(enrichment.screenshots.map(\.absoluteString) == ["https://clipper.example.com/wide.png"],
                "the square logo is rejected, the wide image accepted")
        #expect(enrichment.socialImage?.absoluteString == "https://clipper.example.com/wide.png",
                "the share card is marked, so the product page's banner leaves it out")

        // The service shares the same cache folder, so asking again costs no requests.
        let before = log.all.count
        #expect(await service.enrichment(for: app) == enrichment)
        #expect(log.all.count == before)
    }

    @Test func homepageScreenshotsAreNotSocialImages() async {
        let wide = TestImages.png(width: 1600, height: 1000)
        let session = StubURLProtocol.session { request in
            switch (request.url?.host() ?? "", request.url?.path() ?? "") {
            case ("shots.example.com", "/"):
                return StubURLProtocol.Response(headers: ["Content-Type": "text/html"], body: Data(#"""
                <head><meta property="og:image" content="https://shots.example.com/share.png"></head>
                <body><img src="/img/screenshot-main.png" alt="The main window"></body>
                """#.utf8))
            case ("card.example.com", "/"):
                return StubURLProtocol.Response(headers: ["Content-Type": "text/html"], body: Data(#"""
                <head><meta property="og:image" content="https://card.example.com/share.png"></head>
                """#.utf8))
            default: return StubURLProtocol.Response(body: wide)
            }
        }
        let finder = HomepageImageFinder(session: session)
        #expect(await finder.find(homepage: URL(string: "https://shots.example.com/")!, excluding: [])
            == .screenshots([URL(string: "https://shots.example.com/img/screenshot-main.png")!]),
            "an image on the page named like a screenshot is a screenshot")
        #expect(await finder.find(homepage: URL(string: "https://card.example.com/")!, excluding: [])
            == .socialImage(URL(string: "https://card.example.com/share.png")!),
            "the og:image alone is the page's social image")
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

    @Test func appStoreBackoffIsSharedPerSession() async {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            return StubURLProtocol.Response(status: 403)
        }
        let artwork = AppStoreLookup(directory: temporaryDirectory(), session: session)
        let catalog = AppStoreLookup(directory: temporaryDirectory(), session: session)
        #expect(await artwork.lookup(bundleID: "com.example.a").isAvailable == false)
        #expect(await catalog.lookup(bundleID: "com.example.b").isAvailable == false)
        #expect(log.all.count == 1, "the second lookup on the same session waits out the backoff")
    }

    @Test func gitHubForbiddenWithoutRateLimitBacksOffBriefly() async throws {
        let reset = Date.now.addingTimeInterval(600)
        let session = StubURLProtocol.session { _ in
            // e.g. "Repository access blocked": GitHub sends the rate limit headers on every response.
            StubURLProtocol.Response(status: 403, headers: ["x-ratelimit-remaining": "30",
                                                            "x-ratelimit-reset": String(Int(reset.timeIntervalSince1970))])
        }
        let client = GitHubClient(session: session)
        let asked = Date.now
        guard case .unavailable = await client.info(for: GitHubRepository(owner: "a", name: "blocked")) else {
            Issue.record("expected unavailable"); return
        }
        #expect(client.isBlocked)
        let pause = client.blockedUntil.timeIntervalSince(asked)
        #expect(pause >= GitHubClient.shortBackoff && pause < GitHubClient.shortBackoff + 30,
                "the short back-off, not until the reset")
        #expect(client.blockedUntil < reset.addingTimeInterval(-300))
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

    @Test func gitHubRateLimitBlocksFurtherCalls() async {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            return StubURLProtocol.Response(status: 403, headers: ["x-ratelimit-remaining": "0",
                                                                   "x-ratelimit-reset": String(Int(Date.now.timeIntervalSince1970) + 600)])
        }
        let client = GitHubClient(session: session)
        let repo = GitHubRepository(owner: "a", name: "b")
        guard case .unavailable = await client.info(for: repo) else { Issue.record("expected unavailable"); return }
        #expect(client.isBlocked)
        guard case .unavailable = await client.info(for: GitHubRepository(owner: "c", name: "d")) else {
            Issue.record("expected unavailable"); return
        }
        #expect(log.all.count == 1, "no request while blocked")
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

    @Test func readmeGivesTheDescriptionAndTheRepositoryTheScreenshots() async throws {
        let log = RequestLog()
        let wide = TestImages.png(width: 1440, height: 900)
        let readme = """
        # Clipper

        Clipper keeps a history of everything you copy and lets you paste any of it again with one shortcut, from any app.

        ## Install

        `brew install --cask clipper`
        """
        let session = StubURLProtocol.session { request in
            log.record(request)
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("itunes.apple.com", "/lookup"): return .json(#"{"resultCount":0,"results":[]}"#)
            case ("api.github.com", "/repos/acme/clipper"):
                return .json(#"{"stargazers_count":12,"description":"Clipboard history","html_url":"https://github.com/acme/clipper"}"#)
            case ("api.github.com", "/repos/acme/clipper/releases"): return .json("[]")
            case ("api.github.com", "/repos/acme/clipper/git/trees/HEAD"):
                return .json(#"{"tree":[{"path":"docs/Screenshots/main.png","type":"blob","size":420000},{"path":"Clipper/Assets.xcassets/AppIcon.appiconset/1024.png","type":"blob","size":90000}]}"#)
            case ("raw.githubusercontent.com", "/acme/clipper/HEAD/README.md"): return StubURLProtocol.Response(body: Data(readme.utf8))
            case ("raw.githubusercontent.com", "/acme/clipper/HEAD/docs/Screenshots/main.png"): return StubURLProtocol.Response(body: wide)
            default: return .notFound
            }
        }
        let directory = temporaryDirectory()
        let app = CatalogApp(id: .cask("clipper"), kind: .cask, name: "Clipper", homepage: URL(string: "https://github.com/acme/clipper"))
        let enrichment = await EnrichmentService(
            session: session,
            appStore: AppStoreLookup(directory: directory.appending(path: "AppStore"), session: session),
            github: GitHubClient(session: session), directory: directory.appending(path: "Enrichment")
        ).enrichment(for: app, hints: .init())
        #expect(enrichment.readmeDescription?.hasPrefix("Clipper keeps a history") == true)
        #expect(enrichment.longDescription == nil, "the README replaces the repository's one line")
        #expect(enrichment.screenshots.map(\.path) == ["/acme/clipper/HEAD/docs/Screenshots/main.png"])
        #expect(log.count(path: "/acme/clipper/HEAD/Clipper/Assets.xcassets/AppIcon.appiconset/1024.png") == 0)
    }

    // MARK: Artwork

    @Test func imageDataIsCachedAndValidated() async throws {
        let log = RequestLog()
        let png = TestImages.png(width: 64, height: 64)
        let gate = StubGate()
        let session = StubURLProtocol.session { request in
            log.record(request)
            switch request.url?.path() {
            case "/icon.png":
                gate.wait()
                return StubURLProtocol.Response(body: png)
            case "/page.png": return StubURLProtocol.Response(headers: ["Content-Type": "text/html"], body: Data("<html>".utf8))
            default: return .notFound
            }
        }
        let directory = temporaryDirectory()
        let artwork = LiveArtworkService(cacheDirectory: directory, session: session)
        let url = URL(string: "https://img.example.com/icon.png")!
        async let first = artwork.imageData(at: url)
        async let second = artwork.imageData(at: url)
        let joined = await eventually { await artwork.joinedCallers(imageAt: url) == 1 }
        gate.open()
        let results = await [first, second]
        #expect(joined, "the second request waits for the first one's download")
        #expect(results == [png, png])
        #expect(log.count(path: "/icon.png") == 1, "concurrent requests are coalesced")

        let fresh = LiveArtworkService(cacheDirectory: directory, session: session)
        #expect(await fresh.imageData(at: url) == png)
        #expect(log.count(path: "/icon.png") == 1, "served from the disk cache")

        #expect(await artwork.imageData(at: URL(string: "https://img.example.com/page.png")!) == nil, "non-images are rejected")
        #expect(await artwork.imageData(at: URL(string: "https://img.example.com/missing.png")!) == nil)
        _ = await artwork.imageData(at: URL(string: "https://img.example.com/missing.png")!)
        #expect(log.count(path: "/missing.png") == 1, "failures are negatively cached")
    }

    @Test func imageDataNeverReadsLocalFiles() async throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "local.png")
        try TestImages.png(width: 16, height: 16).write(to: file)
        let artwork = LiveArtworkService(cacheDirectory: directory.appending(path: "Artwork"),
                                         session: StubURLProtocol.session { _ in nil })
        #expect(await artwork.imageData(at: file) == nil)
    }

    @Test func caskFlowIconFallsBackToGitHubMirror() async throws {
        let png = TestImages.png(width: 64, height: 64)
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            switch request.url?.host() {
            case "cdn.jsdelivr.net":
                // jsDelivr's answer while the package is over its size limit.
                return StubURLProtocol.Response(status: 403, headers: ["Cache-Control": "max-age=60"])
            case "raw.githubusercontent.com": return StubURLProtocol.Response(body: png)
            default: return .notFound
            }
        }
        let artwork = LiveArtworkService(cacheDirectory: temporaryDirectory(), session: session)
        let request = ArtworkRequest(appID: .cask("firefox"), name: "Firefox", iconURL: HopperyAPI.caskFlowIconURL(token: "firefox"))
        #expect(await artwork.iconData(for: request) == png)
        #expect(log.all.compactMap(\.url?.absoluteString).last == "https://raw.githubusercontent.com/alielsokary/CaskFlow/icons/firefox.png")
    }

    @Test func iconFallsBackToAppStoreArtwork() async throws {
        let png = TestImages.png(width: 512, height: 512)
        let session = StubURLProtocol.session { request in
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("itunes.apple.com", "/lookup"): return .json(Self.itunesJSON)
            case ("is1-ssl.mzstatic.com", _): return StubURLProtocol.Response(body: png)
            default: return .notFound
            }
        }
        let artwork = LiveArtworkService(cacheDirectory: temporaryDirectory(), session: session)
        let request = ArtworkRequest(appID: .cask("maccy"), name: "Maccy",
                                     iconURL: URL(string: "https://cdn.example.com/missing.png"),
                                     bundleIdentifier: "org.p0deje.Maccy")
        #expect(await artwork.iconData(for: request) == png)
        let unknown = ArtworkRequest(appID: .formula("jq"), name: "jq")
        #expect(await artwork.iconData(for: unknown) == nil)
    }

    @Test func rendersInstalledAppIcon() async throws {
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        try #require(FileManager.default.fileExists(atPath: calculator.path))
        let data = try #require(await LiveArtworkService.renderInstalledIcon(at: calculator))
        let info = try #require(ScreenshotHeuristics.imageInfo(of: data))
        #expect((info.width, info.height) == (256, 256))
        #expect(await LiveArtworkService.renderInstalledIcon(at: URL(fileURLWithPath: "/nope/Missing.app")) == nil)
    }

    @Test func diskCacheTrimsLeastRecentlyUsed() throws {
        let directory = temporaryDirectory()
        let store = ImageStore(directory: directory, maxDiskBytes: 10_000)
        for index in 0..<5 { store.setDisk(Data(count: 2_000), for: "item-\(index)") }
        #expect(store.disk("item-0") != nil, "read: now the most recently used of the five")
        for index in 5..<8 { store.setDisk(Data(count: 2_000), for: "item-\(index)") }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        let total = try files.reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        #expect(total <= 10_000)
        #expect(store.disk("item-1") == nil, "the oldest item that wasn't read again goes first")
        #expect(store.disk("item-0") != nil, "an old item that was read again stays")
        #expect(store.disk("item-7") != nil, "the newest item stays")
    }
}
