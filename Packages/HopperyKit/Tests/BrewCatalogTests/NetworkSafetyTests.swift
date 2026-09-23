//
//  NetworkSafetyTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 20.09.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Synchronization
import Testing

/// Images that point at this Mac or the local network, total deadlines and cookies.
@Suite("Network safety")
struct NetworkSafetyTests {
    // MARK: Homepage images

    @Test(arguments: ["http://192.168.1.10/", "https://nas.local/", "http://127.0.0.1:8080/", "https://[fe80::1]/",
                      "https://10.0.0.5./"])
    func homepagesOnTheLocalNetworkAreNotFetched(_ homepage: String) async {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            return .notFound
        }
        let finder = HomepageImageFinder(session: session)
        #expect(await finder.find(homepage: URL(string: homepage)!, excluding: []) == .missing)
        #expect(log.all.isEmpty)
    }

    @Test func homepageImagesAndRedirectsToTheLocalNetworkAreSkipped() async {
        let log = RequestLog()
        let wide = TestImages.png(width: 1200, height: 630)
        let session = StubURLProtocol.session { request in
            log.record(request)
            switch (request.url?.host() ?? "", request.url?.path() ?? "") {
            case ("app.example.com", "/"):
                return StubURLProtocol.Response(headers: ["Content-Type": "text/html"], body: Data(#"""
                <head><meta property="og:image" content="https://10.0.0.5/wide.png">
                <meta property="og:image" content="https://cdn.example.com/moved.png">
                <meta property="og:image" content="https://cdn.example.com/wide.png"></head>
                """#.utf8))
            case ("cdn.example.com", "/moved.png"):
                return StubURLProtocol.Response(status: 302, headers: ["Location": "https://192.168.1.1/wide.png"])
            case ("cdn.example.com", "/wide.png"): return StubURLProtocol.Response(body: wide)
            case ("moved.example.com", "/"):
                return StubURLProtocol.Response(status: 301, headers: ["Location": "http://192.168.1.1/"])
            default: return StubURLProtocol.Response(body: wide)
            }
        }
        let finder = HomepageImageFinder(session: session)
        #expect(await finder.find(homepage: URL(string: "https://app.example.com/")!, excluding: [])
            == .socialImage(URL(string: "https://cdn.example.com/wide.png")!))
        #expect(await finder.find(homepage: URL(string: "https://moved.example.com/")!, excluding: []) == .missing)
        let hosts = Set(log.all.compactMap { $0.url?.host() })
        #expect(hosts == ["app.example.com", "cdn.example.com", "moved.example.com"])
    }

    // MARK: Deadlines and cookies

    @Test func aServerThatTricklesEndsAtTheDeadline() async throws {
        let session = StubURLProtocol.session { _ in StubURLProtocol.Response(body: Data(#"{"schemaVersion":1,"#.utf8), stalls: true) }
        let started = ContinuousClock.now
        let request = CatalogHTTPClient.request(URL(string: "https://slow.example.com/page.html")!, timeout: 20)
        await #expect(throws: URLError(.timedOut)) {
            try await CatalogHTTPClient.fetchLimited(request, maxBytes: 1_000_000, deadline: 0.3, session: session)
        }
        #expect(ContinuousClock.now - started < .seconds(5), "not the request's 20 s idle timeout")
    }

    @Test func deadlineCancelsWorkThatRunsLonger() async throws {
        let cancelled = Mutex(false)
        await #expect(throws: URLError(.timedOut)) {
            try await withDeadline(0.1) {
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    cancelled.withLock { $0 = true }
                    throw error
                }
                return 1
            }
        }
        #expect(cancelled.withLock { $0 })
        #expect(try await withDeadline(5) { 42 } == 42)
    }

    @Test func catalogSessionNeverKeepsOrSendsCookies() {
        let configuration = URLSession.brewCatalog.configuration
        #expect(configuration.httpCookieAcceptPolicy == .never)
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.timeoutIntervalForResource == 600)
    }
}

// MARK: - Enrichment cache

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

    private static func gitHub(_ log: RequestLog, delay: TimeInterval? = nil) -> StubURLProtocol.Handler {
        let delayed = Mutex(delay)
        return { request in
            log.record(request)
            switch request.url?.path() {
            case "/repos/acme/clipper":
                // Only the first answer is slow (the URL loading thread waits, like a slow server).
                if let delay = delayed.withLock({ value in defer { value = nil }; return value }) {
                    Thread.sleep(forTimeInterval: delay)
                }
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
        let service = Self.service(StubURLProtocol.session(Self.gitHub(log, delay: 0.3)))
        async let first = service.enrichment(for: Self.app, hints: .init())
        async let second = service.enrichment(for: Self.app, hints: .init())
        let (a, b) = await (first, second)
        #expect(a.githubStars == 7)
        #expect(a == b)
        #expect(log.count(path: "/repos/acme/clipper") == 1)
    }

    @Test func aCancelledLookupIsNotKept() async {
        let log = RequestLog()
        let service = Self.service(StubURLProtocol.session(Self.gitHub(log, delay: 0.5)))
        let page = Task { await service.enrichment(for: Self.app, hints: .init()) }
        // Cancel once the repository request is under way, however busy the machine is.
        var waited = 0
        while log.count(path: "/repos/acme/clipper") == 0, waited < 300 {
            try? await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
        page.cancel()
        _ = await page.value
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

// MARK: - Shared tasks

@Suite("Shared tasks")
struct SharedTasksTests {
    /// Opens once; `wait()` returns when it's open.
    actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }

    private static func until(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func callersShareTheWorkAndOneCancelledCallerDoesntStopIt() async {
        let tasks = SharedTasks<String, String>()
        let gate = Gate()
        let starts = Mutex(0)
        let work: @Sendable () async -> String = {
            starts.withLock { $0 += 1 }
            await gate.wait()
            return Task.isCancelled ? "cancelled" : "done"
        }
        let first = Task { await tasks.run("k", work) }
        await Self.until { starts.withLock { $0 } == 1 }
        let second = Task { await tasks.run("k", work) }
        try? await Task.sleep(for: .milliseconds(50))
        first.cancel()
        await gate.open()
        #expect(await second.value == "done")
        #expect(await first.value == "done")
        #expect(starts.withLock { $0 } == 1)
        #expect(await tasks.run("k") { "fresh" } == "fresh", "the next call starts new work")
    }

    @Test func workIsCancelledWhenEveryCallerIsGone() async {
        let tasks = SharedTasks<String, String>()
        let started = Mutex(false)
        let caller = Task {
            await tasks.run("k") {
                started.withLock { $0 = true }
                await Self.until { Task.isCancelled }
                return Task.isCancelled ? "cancelled" : "done"
            }
        }
        await Self.until { started.withLock { $0 } }
        caller.cancel()
        #expect(await caller.value == "cancelled")
        #expect(await tasks.run("k") { "fresh" } == "fresh", "the next call starts new work")
    }
}
