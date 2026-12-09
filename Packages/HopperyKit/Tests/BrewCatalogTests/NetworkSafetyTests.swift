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
    }
}
