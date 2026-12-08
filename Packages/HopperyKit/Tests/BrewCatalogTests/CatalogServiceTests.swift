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
        #expect(log.all.first?.value(forHTTPHeaderField: "User-Agent") == "Hoppery/1.0 (macOS)")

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
        let session = StubURLProtocol.session { request in
            log.record(request)
            Thread.sleep(forTimeInterval: 0.1)
            return .json("shared")
        }
        let resource = CachedResource<String>(key: "shared-v1", url: URL(string: "https://data.example.com/s.json")!,
                                              maxAge: 60) { String(decoding: $0, as: UTF8.self) }
        let client = CatalogHTTPClient(session: session, store: CatalogDiskStore(directory: temporaryDirectory()))
        async let first = client.load(resource, policy: .reload)
        async let second = client.load(resource, policy: secondPolicy)
        let values = try await [first, second]
        #expect(values == ["shared", "shared"])
        #expect(log.all.count == 1)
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
        #expect(snapshot.app(.cask("rectangle"))?.addedDate != nil)
        #expect(snapshot.app(.cask("thorium-old"))?.id == .cask("thorium-fixture"))
        #expect(snapshot.stories.map(\.id) == ["2026-12-07-0"])
        #expect(snapshot.analytics[.topFormulae]?[.days30]?.first?.id == .formula("jq"))
        #expect(["/casks.json", "/formulae.json", "/discover.json"].map { log.count(path: $0) } == [1, 1, 1])

        // A new process, offline: the cache serves everything.
        let offline = LiveCatalogService(cacheDirectory: directory, session: StubURLProtocol.session { _ in nil }, seed: { .none })
        let cached = try await offline.loadSnapshot(input, policy: .cachedOnly)
        #expect(Set(cached.apps.keys) == Set(snapshot.apps.keys))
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
