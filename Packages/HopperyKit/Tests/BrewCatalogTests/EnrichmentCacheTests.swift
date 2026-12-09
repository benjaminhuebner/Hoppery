//
//  EnrichmentCacheTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

@Suite("Enrichment cache")
struct EnrichmentCacheTests {
    private static func service(_ session: URLSession, directory: URL = temporaryDirectory()) -> EnrichmentService {
        EnrichmentService(session: session,
                          appStore: AppStoreLookup(directory: directory.appending(path: "AppStore"), session: session),
                          github: GitHubClient(session: session), directory: directory.appending(path: "Enrichment"))
    }

    private static let app = CatalogApp(id: .cask("clipper"), kind: .cask, name: "Clipper",
                                        homepage: URL(string: "https://github.com/acme/clipper"),
                                        screenshots: [URL(string: "https://cdn.example.com/shot.png")!])

    /// GitHub's API for acme/clipper; with a `gate`, the repository's answer waits until it opens.
    private static func gitHub(_ log: RequestLog, gate: StubGate? = nil) -> StubURLProtocol.Handler {
        { request in
            log.record(request)
            switch request.url?.path() {
            case "/repos/acme/clipper":
                gate?.wait()
                return .json(#"{"stargazers_count":7,"html_url":"https://github.com/acme/clipper"}"#)
            case "/repos/acme/clipper/releases":
                return .json(#"[{"body":"Faster.","tag_name":"v1.0","published_at":"2026-09-16T12:00:00Z","draft":false}]"#)
            default:
                return .notFound
            }
        }
    }

    @Test func concurrentRequestsShareOneLookup() async {
        let log = RequestLog()
        let gate = StubGate()
        let service = Self.service(StubURLProtocol.session(Self.gitHub(log, gate: gate)))
        async let first = service.enrichment(for: Self.app, hints: .init())
        async let second = service.enrichment(for: Self.app, hints: .init())
        let joined = await eventually { service.lookups.callerCount(Self.app.id) == 2 }
        gate.open()
        let (a, b) = await (first, second)
        #expect(joined, "both requests wait for the same lookup")
        #expect(a.githubStars == 7)
        #expect(a == b)
        #expect(log.count(path: "/repos/acme/clipper") == 1)
    }

    @Test func aCancelledLookupIsNotKept() async {
        let log = RequestLog()
        let gate = StubGate()
        let service = Self.service(StubURLProtocol.session(Self.gitHub(log, gate: gate)))
        let page = Task { await service.enrichment(for: Self.app, hints: .init()) }
        // Cancelled while the repository request is under way.
        let asked = await eventually { log.count(path: "/repos/acme/clipper") == 1 }
        page.cancel()
        gate.open()
        _ = await page.value
        #expect(asked)
        let again = await service.enrichment(for: Self.app, hints: .init())
        #expect(again.githubStars == 7, "looked up again, not served the cancelled result")
        #expect(log.count(path: "/repos/acme/clipper") == 2)
    }

    @Test func aResultWithoutAnswersIsReusedOnlyBriefly() async {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            return nil  // offline
        }
        let service = Self.service(session)
        let app = CatalogApp(id: .cask("x"), kind: .cask, name: "X", homepage: URL(string: "https://github.com/a/b"),
                             bundleIdentifier: "com.example.x")
        #expect(await service.enrichment(for: app, hints: .init()) == .empty)
        let asked = log.all.count
        #expect(asked > 0)
        #expect(await service.enrichment(for: app, hints: .init()) == .empty)
        #expect(log.all.count == asked, "reused for \(EnrichmentService.unavailableTTL) s")
        service.clearMemory()
        _ = await service.enrichment(for: app, hints: .init())
        #expect(log.all.count > asked, "never written to disk: asked again once the short lifetime is over")
    }

    @Test func completeResultsComeFromMemoryAfterTheFirstRead() async throws {
        let log = RequestLog()
        let directory = temporaryDirectory()
        let service = Self.service(StubURLProtocol.session(Self.gitHub(log)), directory: directory)
        let first = await service.enrichment(for: Self.app, hints: .init())
        try FileManager.default.removeItem(at: directory.appending(path: "Enrichment"))
        #expect(await service.enrichment(for: Self.app, hints: .init()) == first)
        #expect(log.count(path: "/repos/acme/clipper") == 1)
    }

    // MARK: Kept results, pictures

    private static let plainApp = CatalogApp(id: .cask("clipper"), kind: .cask, name: "Clipper",
                                             homepage: URL(string: "https://github.com/acme/clipper"))

    /// Makes every kept result look as if it had been looked up `age` earlier.
    private static func age(_ directory: URL, by age: TimeInterval) throws {
        let folder = directory.appending(path: "Enrichment")
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            guard var entry = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any],
                  let fetchedAt = entry["fetchedAt"] as? Double else { continue }
            entry["fetchedAt"] = fetchedAt - age
            try JSONSerialization.data(withJSONObject: entry).write(to: file)
        }
    }

    @Test func anOldResultIsKeptForShowingAtOnceAndLookedUpAgain() async throws {
        let log = RequestLog()
        let directory = temporaryDirectory()
        let session = StubURLProtocol.session(Self.gitHub(log))
        let first = await Self.service(session, directory: directory).enrichment(for: Self.app, hints: .init())
        #expect(first.githubStars == 7)
        try Self.age(directory, by: 2 * 24 * 3600)
        // A new service has nothing in memory, as after a restart.
        let service = Self.service(session, directory: directory)
        #expect(service.keptEnrichment(for: Self.app.id) == first, "two days old: still shown at once")
        #expect(log.count(path: "/repos/acme/clipper") == 1, "without a request")
        #expect(await service.enrichment(for: Self.app, hints: .init()) == first)
        #expect(log.count(path: "/repos/acme/clipper") == 2, "and looked up again, being older than a day")
        try Self.age(directory, by: EnrichmentService.keepLimit)
        #expect(Self.service(session, directory: directory).keptEnrichment(for: Self.app.id) == nil, "not forever")
    }

    @Test func aLookupThatComesBackWithLessKeepsTheCompleteResult() async throws {
        let directory = temporaryDirectory()
        let first = await Self.service(StubURLProtocol.session(Self.gitHub(RequestLog())), directory: directory)
            .enrichment(for: Self.app, hints: .init())
        #expect(first.releases.count == 1)
        try Self.age(directory, by: 2 * 24 * 3600)

        // Offline: no source answers.
        let offline = Self.service(StubURLProtocol.session { _ in nil }, directory: directory)
        #expect(await offline.enrichment(for: Self.app, hints: .init()) == first, "the page keeps what it shows")

        // GitHub's hourly limit: the repository answers, the releases don't.
        let limited = StubURLProtocol.session { request in
            request.url?.path() == "/repos/acme/clipper"
                ? .json(#"{"stargazers_count":9,"html_url":"https://github.com/acme/clipper"}"#) : nil
        }
        let service = Self.service(limited, directory: directory)
        #expect(await service.enrichment(for: Self.app, hints: .init()) == first, "not the result without releases")
        #expect(Self.service(limited, directory: directory).keptEnrichment(for: Self.app.id) == first)
    }

    @Test func picturesAreLookedUpWithoutGitHubsAPI() async {
        let log = RequestLog()
        let wide = TestImages.png(width: 1600, height: 1000)
        let api = Self.gitHub(RequestLog())
        let session = StubURLProtocol.session { request in
            log.record(request)
            switch (request.url?.host(), request.url?.path()) {
            case ("raw.githubusercontent.com", "/acme/clipper/HEAD/README.md"):
                return StubURLProtocol.Response(body: Data("![Main](docs/main.png)".utf8))
            case ("raw.githubusercontent.com", "/acme/clipper/HEAD/docs/main.png"):
                return StubURLProtocol.Response(body: wide)
            default:
                return api(request)
            }
        }
        let directory = temporaryDirectory()
        let pictures = await Self.service(session, directory: directory).screenshots(for: Self.plainApp, hints: .init())
        #expect(pictures.map(\.lastPathComponent) == ["main.png"])
        #expect(!log.all.contains { $0.url?.host() == "api.github.com" }, "GitHub's API allows 60 requests an hour")

        // The product page shows them at once, and still gets everything else.
        let service = Self.service(session, directory: directory)
        #expect(service.keptEnrichment(for: Self.plainApp.id)?.screenshots == pictures)
        let asked = log.all.count
        #expect(await service.screenshots(for: Self.plainApp, hints: .init()) == pictures)
        #expect(log.all.count == asked, "kept")
        let full = await service.enrichment(for: Self.plainApp, hints: .init())
        #expect(full.githubStars == 7, "a result looked up for its pictures never answers for the full one")
        #expect(full.screenshots == pictures)
    }

    @Test func anAppOnGitHubWithoutAPictureGetsTheFullLookupOnce() async {
        let log = RequestLog()
        let session = StubURLProtocol.session(Self.gitHub(log))
        let directory = temporaryDirectory()
        #expect(await Self.service(session, directory: directory).screenshots(for: Self.plainApp, hints: .init()).isEmpty)
        #expect(log.count(path: "/repos/acme/clipper") == 1, "no picture in the README: the repository's files are looked through")
        #expect(await Self.service(session, directory: directory).screenshots(for: Self.plainApp, hints: .init()).isEmpty)
        #expect(log.count(path: "/repos/acme/clipper") == 1, "kept: not asked again")
    }
}
