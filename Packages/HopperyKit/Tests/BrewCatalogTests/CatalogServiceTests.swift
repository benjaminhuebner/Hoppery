//
//  CatalogServiceTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Synchronization
import Testing

@Suite("HTTP cache and service")
struct CatalogServiceTests {
    // MARK: HTTP cache

    @Test func revalidatesWithETagAndFallsBackToCache() async throws {
        let directory = temporaryDirectory()
        let log = RequestLog()
        let state = Mutex((body: "one", etag: "\"v1\"", failing: false))
        let session = StubURLProtocol.session { request in
            log.record(request)
            let current = state.withLock { $0 }
            if current.failing { return StubURLProtocol.Response(status: 500) }
            if request.value(forHTTPHeaderField: "If-None-Match") == current.etag { return StubURLProtocol.Response(status: 304) }
            return .json(current.body, headers: ["ETag": current.etag])
        }
        let url = URL(string: "https://data.example.com/doc.json")!
        let resource = CachedResource<String>(key: "doc-v1", url: url, maxAge: 3600) { String(decoding: $0, as: UTF8.self) }
        let client = CatalogHTTPClient(session: session, store: CatalogDiskStore(directory: directory))

        await #expect(throws: CatalogFetchError.self) { try await client.load(resource, policy: .cachedOnly) }
        #expect(try await client.load(resource, policy: .preferCache) == "one")
        #expect(try await client.load(resource, policy: .preferCache) == "one")
        #expect(log.all.count == 1, "fresh cache answers without the network")
        #expect(log.all.first?.value(forHTTPHeaderField: "User-Agent") == UserAgent.hoppery)

        #expect(try await client.load(resource, policy: .reload) == "one")
        #expect(log.all.count == 2)
        #expect(log.all.last?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")

        let coldClient = CatalogHTTPClient(session: session, store: CatalogDiskStore(directory: directory))
        #expect(try await coldClient.load(resource, policy: .cachedOnly) == "one", "read back from disk")

        state.withLock { $0.failing = true }
        #expect(try await coldClient.load(resource, policy: .reload) == "one", "offline/server error falls back to cache")

        state.withLock { $0 = (body: "two", etag: "\"v2\"", failing: false) }
        #expect(try await coldClient.load(resource, policy: .reload) == "two")
        #expect(try await CatalogHTTPClient(session: session, store: CatalogDiskStore(directory: directory))
            .load(resource, policy: .cachedOnly) == "two")
    }

    @Test func recentFailuresAreNotRetriedByPreferCache() async throws {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            return StubURLProtocol.Response(status: 503)
        }
        let resource = CachedResource<String>(key: "down-v1", url: URL(string: "https://down.example.com/d.json")!,
                                              maxAge: 60) { String(decoding: $0, as: UTF8.self) }
        let client = CatalogHTTPClient(session: session, store: CatalogDiskStore(directory: temporaryDirectory()))
        await #expect(throws: CatalogFetchError.self) { try await client.load(resource, policy: .preferCache) }
        await #expect(throws: CatalogFetchError.self) { try await client.load(resource, policy: .preferCache) }
        #expect(log.all.count == 1, "the second attempt is skipped during the backoff")
        await #expect(throws: CatalogFetchError.self) { try await client.load(resource, policy: .reload) }
        #expect(log.all.count == 2, "an explicit reload always tries again")
    }

    /// A second load with the same policy joins the first one's load; with another policy, its download.
    @Test(arguments: [CachePolicy.reload, .preferCache])
    func concurrentLoadsShareOneDownload(secondPolicy: CachePolicy) async throws {
        let log = RequestLog()
        let gate = StubGate()
        let session = StubURLProtocol.session { request in
            log.record(request)
            gate.wait()
            return .json("shared")
        }
        let resource = CachedResource<String>(key: "shared-v1", url: URL(string: "https://data.example.com/s.json")!,
                                              maxAge: 60) { String(decoding: $0, as: UTF8.self) }
        let client = CatalogHTTPClient(session: session, store: CatalogDiskStore(directory: temporaryDirectory()))
        async let first = client.load(resource, policy: .reload)
        async let second = client.load(resource, policy: secondPolicy)
        let joined = await eventually { client.joinedCallers("shared-v1") == 1 }
        gate.open()
        let values = try await [first, second]
        #expect(joined, "one load waits for the other's")
        #expect(values == ["shared", "shared"])
        #expect(log.all.count == 1)
    }

    /// The server confirms the cached copy (304), but it can't be read back: asked again without validators.
    @Test func aConfirmedCopyThatCantBeReadIsDownloadedAgain() async throws {
        let directory = temporaryDirectory()
        let url = URL(string: "https://data.example.com/doc.json")!
        let store = CatalogDiskStore(directory: directory)
        try store.write("doc-v1", meta: ResourceMeta(url: url, etag: "\"v1\"", fetchedAt: .distantPast),
                        payload: Data("not the cached shape".utf8))
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"" { return StubURLProtocol.Response(status: 304) }
            return .json(#""fresh""#, headers: ["ETag": "\"v2\""])
        }
        let resource = CachedResource<String>(key: "doc-v1", url: url, maxAge: 3600) {
            try JSONDecoder().decode(String.self, from: $0)
        }
        let client = CatalogHTTPClient(session: session, store: store)
        #expect(try await client.load(resource, policy: .reload) == "fresh")
        #expect(log.all.map { $0.value(forHTTPHeaderField: "If-None-Match") } == ["\"v1\"", nil])
        #expect(store.meta("doc-v1")?.etag == "\"v2\"")
    }

    // MARK: Byte limit

    private static func fetch(_ response: StubURLProtocol.Response, maxBytes: Int,
                              truncate: Bool = false) async throws -> Data {
        let session = StubURLProtocol.session { _ in response }
        let request = CatalogHTTPClient.request(URL(string: "https://data.example.com/big.bin")!, timeout: 20)
        return try await CatalogHTTPClient.fetchLimited(request, maxBytes: maxBytes, deadline: 20, truncate: truncate,
                                                        session: session).0
    }

    private static func isTooLarge(_ error: CatalogFetchError?, limit: Int) -> Bool {
        if case .tooLarge(limit)? = error { true } else { false }
    }

    @Test func aStatedLengthOverTheLimitIsRefusedBeforeTheBody() async {
        // The body is short: only the stated length can make it fail.
        let response = StubURLProtocol.Response(headers: ["Content-Length": "5000"], body: Data(count: 10))
        let error = await #expect(throws: CatalogFetchError.self) { try await Self.fetch(response, maxBytes: 1000) }
        #expect(Self.isTooLarge(error, limit: 1000))
    }

    @Test func aBodyOverTheLimitIsRefusedWhileItStreams() async {
        let response = StubURLProtocol.Response(body: Data(count: 1001))
        let error = await #expect(throws: CatalogFetchError.self) { try await Self.fetch(response, maxBytes: 1000) }
        #expect(Self.isTooLarge(error, limit: 1000))
    }

    @Test func aBodyOfExactlyTheLimitIsAccepted() async throws {
        let body = Data((0..<1000).map { UInt8($0 % 256) })
        let response = StubURLProtocol.Response(headers: ["Content-Length": "1000"], body: body)
        #expect(try await Self.fetch(response, maxBytes: 1000) == body)
    }

    @Test func truncatingKeepsTheStartOfALongerBody() async throws {
        let body = Data((0..<5000).map { UInt8($0 % 256) })
        let response = StubURLProtocol.Response(headers: ["Content-Length": "5000"], body: body)
        #expect(try await Self.fetch(response, maxBytes: 1000, truncate: true) == body.prefix(1000))
    }

    // MARK: Service end to end

    private static func catalogHandler(log: RequestLog) -> StubURLProtocol.Handler {
        { request in
            log.record(request)
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("formulae.brew.sh", "/api/cask.json"):
                return .json(Fixtures.casksJSON, headers: ["ETag": "\"casks\""])
            case ("formulae.brew.sh", "/api/formula.json"):
                return .json(Fixtures.formulaeJSON)
            case ("formulae.brew.sh", let path) where path.hasPrefix("/api/analytics/cask-install/"):
                return StubURLProtocol.Response(body: Fixtures.analyticsJSON(rows: [("firefox", "12,654"), ("rectangle", "3,001")]))
            case ("formulae.brew.sh", let path) where path.hasPrefix("/api/analytics/install-on-request/"):
                return StubURLProtocol.Response(body: Fixtures.analyticsJSON(kind: "formula", rows: [("jq", "57,152")]))
            case ("github.com", "/alielsokary/CaskFlow/releases/latest/download/categories.json"):
                return .json(#"{"tokenToCategory":{"firefox":{"primary":"browsers","secondary":[]}},"iconTokens":["firefox"],"appIdentities":{}}"#)
            case ("github.com", "/alielsokary/CaskFlow/releases/latest/download/added_dates.json"):
                return .json(#"{"tokenAddedDates":{"rectangle":"2017-01-01T00:00:00Z"}}"#)
            case ("api.example.com", "/updated.json"):
                return .json(#"{"updatedAt":"2026-12-09T04:41:00Z","days":30,"casks":{"firefox":"2026-12-08T23:53:24Z"},"formulae":{"jq":"2026-12-01T10:00:00Z"}}"#)
            default:
                return .notFound
            }
        }
    }

    @Test func loadsMergesAndServesFromCacheOffline() async throws {
        let directory = temporaryDirectory()
        let log = RequestLog()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let seed = APISeed(
            casks: APICasks(updatedAt: date, casks: [APIPackage(token: "rectangle",
                                                                subtitle: ["en": "Snap windows with keys or drag"])]),
            discover: APIDiscover(updatedAt: date, edition: "2026-12-07", featured: [
                .init(app: .cask("rectangle"), kind: "new", label: ["en": "NEW ON HOMEBREW"], title: ["en": "Windows"],
                      reason: ["en": "Snaps windows."], validUntil: .distantFuture),
            ], collections: []))
        let service = LiveCatalogService(cacheDirectory: directory, session: StubURLProtocol.session(Self.catalogHandler(log: log)),
                                         seed: { seed })
        let input = Fixtures.input(cli: true)
        let snapshot = try await service.loadSnapshot(input, policy: .preferCache)

        #expect(Set(snapshot.apps.keys) == [.cask("firefox"), .cask("rectangle"), .cask("thorium-fixture"), .cask("codex"),
                                            .cask("zoom"), .formula("jq"), .formula("python@3.14")])
        let firefox = try #require(snapshot.app(.cask("firefox")))
        #expect(firefox.installs30d == 12_654)
        #expect(firefox.categories == [.browsers])
        #expect(firefox.iconURL == HopperyAPI.caskFlowIconURL(token: "firefox"))
        #expect(snapshot.app(.cask("rectangle"))?.iconURL == nil, "not in CaskFlow's icon list")
        #expect(snapshot.app(.cask("rectangle"))?.subtitle == "Snap windows with keys or drag", "bundled copy used when the API 404s")
        #expect(snapshot.app(.cask("rectangle"))?.addedDate == ISODate.parse("2017-01-01T00:00:00Z"))
        #expect(firefox.updatedDate == ISODate.parse("2026-12-08T23:53:24Z"))
        #expect(snapshot.app(.formula("jq"))?.updatedDate == ISODate.parse("2026-12-01T10:00:00Z"))
        #expect(snapshot.app(.cask("rectangle"))?.updatedDate == nil)
        #expect(snapshot.app(.cask("thorium-old"))?.id == .cask("thorium-fixture"))
        #expect(snapshot.stories.map(\.id) == ["2026-12-07-0"])
        #expect(snapshot.analytics[.topFormulae]?[.days30]?.first?.id == .formula("jq"))
        #expect(["/casks.json", "/formulae.json", "/discover.json", "/updated.json"].map { log.count(path: $0) }
                == [1, 1, 1, 1])

        // A new process, offline: the cache serves everything.
        let offline = LiveCatalogService(cacheDirectory: directory, session: StubURLProtocol.session { _ in nil }, seed: { .none })
        let cached = try await offline.loadSnapshot(input, policy: .cachedOnly)
        #expect(Set(cached.apps.keys) == Set(snapshot.apps.keys))
        #expect(cached.app(.cask("firefox"))?.updatedDate == firefox.updatedDate)
        let stale = try await offline.loadSnapshot(input, policy: .reload)
        #expect(stale.apps.count == snapshot.apps.count)

        // Without command line tools formula.json isn't needed.
        let guiOnly = try await offline.loadSnapshot(Fixtures.input(cli: false), policy: .cachedOnly)
        #expect(guiOnly.app(.formula("jq")) == nil)
        #expect(guiOnly.analytics[.topFormulae] == nil)

        await offline.clearCache()
        let cleared = try await offline.loadSnapshot(input, policy: .cachedOnly)
        #expect(cleared.isEmpty)
    }

    /// Of the downloaded and the bundled `discover.json`, the one updated last is shown.
    @Test(arguments: [true, false])
    func theNewerOfTheDownloadedAndTheBundledFileIsShown(downloadIsNewer: Bool) async throws {
        func discover(_ edition: String, featuring app: AppID, updatedAt: Date) -> APIDiscover {
            APIDiscover(updatedAt: updatedAt, edition: edition, featured: [
                .init(app: app, kind: "new", label: ["en": "NEW"], title: ["en": "Featured"], reason: ["en": "Picked."],
                      validUntil: .distantFuture),
            ], collections: [])
        }
        let bundledDate = Date(timeIntervalSince1970: 1_700_000_000)
        let bundled = discover("bundled", featuring: .cask("rectangle"), updatedAt: bundledDate)
        let downloaded = discover("downloaded", featuring: .cask("firefox"),
                                  updatedAt: bundledDate.addingTimeInterval(downloadIsNewer ? 86_400 : -86_400))
        let body = try JSONEncoder.brew.encode(downloaded)
        let log = RequestLog()
        let homebrew = Self.catalogHandler(log: log)
        let session = StubURLProtocol.session { request in
            guard request.url?.host() == "api.example.com", request.url?.path() == "/discover.json" else {
                return homebrew(request)
            }
            log.record(request)
            return StubURLProtocol.Response(headers: ["Content-Type": "application/json"], body: body)
        }
        let service = LiveCatalogService(cacheDirectory: temporaryDirectory(), session: session,
                                         seed: { APISeed(discover: bundled) })
        let snapshot = try await service.loadSnapshot(Fixtures.input(cli: false), policy: .preferCache)
        #expect(log.count(path: "/discover.json") == 1)
        #expect(snapshot.stories.map(\.id) == [downloadIsNewer ? "downloaded-0" : "bundled-0"])
    }

    @Test func firstLaunchOfflineFailsClearly() async throws {
        let service = LiveCatalogService(cacheDirectory: temporaryDirectory(), session: StubURLProtocol.session { _ in nil },
                                         seed: { .none })
        let empty = try await service.loadSnapshot(Fixtures.input(), policy: .cachedOnly)
        #expect(empty.isEmpty)
        do {
            _ = try await service.loadSnapshot(Fixtures.input(), policy: .preferCache)
            Issue.record("Expected an error")
        } catch let error as BrewError {
            guard case .network(let message) = error else { Issue.record("Unexpected \(error)"); return }
            // Only the reason: the app puts "Couldn’t load the latest apps." in front of it.
            #expect(!message.isEmpty && !message.contains("catalog"))
        }
    }
}
