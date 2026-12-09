//
//  DownloadSizeTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 20.09.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

/// The product page's download size: HEAD, the ranged GET after it, what counts as unknown, redirects, the deadline,
/// and the cache.
@Suite("Download size")
struct DownloadSizeTests {
    private static let file = URL(string: "https://downloads.example.com/App-2.0.dmg")!
    private static let diskImage = ["Content-Type": "application/x-apple-diskimage"]

    private static func probe(_ log: RequestLog, directory: URL = temporaryDirectory(), deadline: TimeInterval = 8,
                              _ handler: @escaping @Sendable (URLRequest) -> StubURLProtocol.Response?) -> DownloadSizeProbe {
        let session = StubURLProtocol.session { request in
            log.record(request)
            return handler(request)
        }
        return DownloadSizeProbe(session: session, directory: directory, deadline: deadline)
    }

    // MARK: Requests

    @Test func headReportsTheSize() async throws {
        let log = RequestLog()
        let probe = Self.probe(log) { _ in
            StubURLProtocol.Response(headers: Self.diskImage.merging(["Content-Length": "148213760"]) { a, _ in a })
        }
        #expect(await probe.size(of: Self.file) == 148_213_760)
        #expect(log.all.count == 1)
        let request = try #require(log.all.first)
        #expect(request.httpMethod == "HEAD")
        #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
        #expect(request.value(forHTTPHeaderField: "Range") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == UserAgent.hoppery)
    }

    /// No Content-Length, or HEAD refused: a GET for the first byte, whose Content-Range names the total.
    @Test(arguments: [StubURLProtocol.Response(headers: ["Content-Type": "application/octet-stream"]),
                      StubURLProtocol.Response(status: 405),
                      StubURLProtocol.Response(headers: ["Content-Length": "0"])])
    func headWithoutLengthAsksForTheFirstByte(_ head: StubURLProtocol.Response) async {
        let log = RequestLog()
        let probe = Self.probe(log) { request in
            if request.httpMethod == "HEAD" { return head }
            return StubURLProtocol.Response(status: 206, headers: ["Content-Range": "bytes 0-0/987654321",
                                                                   "Content-Length": "1"], body: Data([0]))
        }
        #expect(await probe.size(of: Self.file) == 987_654_321)
        #expect(log.all.map(\.httpMethod) == ["HEAD", "GET"])
        #expect(log.all.last?.value(forHTTPHeaderField: "Range") == "bytes=0-0")
        #expect(log.all.last?.value(forHTTPHeaderField: "Accept-Encoding") == "identity")
    }

    @Test func aServerThatIgnoresTheRangeStillNamesTheLength() async {
        let log = RequestLog()
        let probe = Self.probe(log) { request in
            if request.httpMethod == "HEAD" { return StubURLProtocol.Response(status: 403) }
            return StubURLProtocol.Response(headers: ["Content-Length": "2500000"], body: Data(count: 4096))
        }
        #expect(await probe.size(of: Self.file) == 2_500_000)
    }

    @Test(arguments: [
        // A download page, not the file: no GET follows.
        StubURLProtocol.Response(headers: ["Content-Type": "text/html; charset=utf-8", "Content-Length": "5000000"]),
        StubURLProtocol.Response(headers: ["Content-Type": "application/xhtml+xml", "Content-Length": "5000000"]),
        // Too small for an app, too large to be one.
        StubURLProtocol.Response(headers: ["Content-Length": "4096"]),
        StubURLProtocol.Response(headers: ["Content-Length": "75000000000"]),
    ])
    func pagesAndImplausibleSizesAreUnknown(_ head: StubURLProtocol.Response) async {
        let log = RequestLog()
        let probe = Self.probe(log) { _ in head }
        #expect(await probe.size(of: Self.file) == nil)
        #expect(log.all.map(\.httpMethod) == ["HEAD"])
    }

    @Test func aCompressedOrUnstatedTotalIsUnknown() async {
        let log = RequestLog()
        let probe = Self.probe(log) { request in
            if request.httpMethod == "HEAD" {
                return StubURLProtocol.Response(headers: ["Content-Encoding": "gzip", "Content-Length": "3000000"])
            }
            return StubURLProtocol.Response(status: 206, headers: ["Content-Range": "bytes 0-0/*"])
        }
        #expect(await probe.size(of: Self.file) == nil)
        #expect(log.all.count == 2)
    }

    @Test func redirectsAreFollowedOverHTTPS() async {
        let log = RequestLog()
        let probe = Self.probe(log) { request in
            switch request.url?.host() {
            case "downloads.example.com":
                StubURLProtocol.Response(status: 302, headers: ["Location": "https://cdn.example.net/App-2.0.dmg"])
            default:
                StubURLProtocol.Response(headers: Self.diskImage.merging(["Content-Length": "31000000"]) { a, _ in a })
            }
        }
        #expect(await probe.size(of: Self.file) == 31_000_000)
        #expect(log.all.last?.httpMethod == "HEAD", "the redirect keeps the method")
    }

    @Test(arguments: ["http://cdn.example.net/App-2.0.dmg", "https://localhost/App-2.0.dmg",
                      "https://192.168.1.10/App-2.0.dmg", "https://nas.local/App-2.0.dmg"])
    func redirectsToHTTPOrTheLocalNetworkAreNotFollowed(_ target: String) async {
        let log = RequestLog()
        let probe = Self.probe(log) { request in
            if request.url?.host() == "downloads.example.com" {
                return StubURLProtocol.Response(status: 302, headers: ["Location": target])
            }
            return StubURLProtocol.Response(headers: ["Content-Length": "31000000"])
        }
        #expect(await probe.size(of: Self.file) == nil)
        #expect(log.all.allSatisfy { $0.url?.host() == "downloads.example.com" })
        #expect(log.all.count == 1, "the GET would only meet the same redirect")
    }

    @Test(arguments: ["http://downloads.example.com/App.dmg", "https://localhost/App.dmg", "https://127.0.0.1/App.dmg",
                      "https://10.0.0.5/App.dmg", "https://printer.local/App.dmg", "https://[::1]/App.dmg"])
    func addressesOnThisMacOrInPlainHTTPAreNeverAsked(_ address: String) async {
        let log = RequestLog()
        let probe = Self.probe(log) { _ in StubURLProtocol.Response(headers: ["Content-Length": "31000000"]) }
        #expect(await probe.size(of: URL(string: address)!) == nil)
        #expect(log.all.isEmpty)
    }

    @Test func aServerTooSlowToAnswerEndsAtTheDeadline() async {
        let log = RequestLog()
        let directory = temporaryDirectory()
        let probe = Self.probe(log, directory: directory, deadline: 0.2) { _ in .silent }
        let started = ContinuousClock.now
        #expect(await probe.size(of: Self.file) == nil)
        #expect(ContinuousClock.now - started < .seconds(5), "not the request's own timeout")
    }

    // MARK: Cache

    @Test func concurrentRequestsShareOneProbeAndTheAnswerIsKept() async {
        let log = RequestLog()
        let directory = temporaryDirectory()
        let gate = StubGate()
        let handler: @Sendable (URLRequest) -> StubURLProtocol.Response? = { _ in
            gate.wait()
            return StubURLProtocol.Response(headers: ["Content-Length": "64000000"])
        }
        let probe = Self.probe(log, directory: directory, handler)
        async let a = probe.size(of: Self.file)
        async let b = probe.size(of: Self.file)
        let joined = await eventually { probe.probes.callerCount(Self.file) == 2 }
        gate.open()
        let sizes = await [a, b]
        #expect(joined, "both wait for the same probe")
        #expect(sizes == [64_000_000, 64_000_000])
        #expect(log.all.count == 1)

        #expect(await probe.size(of: Self.file) == 64_000_000)
        #expect(log.all.count == 1, "kept in memory")

        let relaunched = Self.probe(log, directory: directory, handler)
        #expect(await relaunched.size(of: Self.file) == 64_000_000)
        #expect(log.all.count == 1, "kept on disk")

        let other = URL(string: "https://downloads.example.com/App-2.1.dmg")!
        #expect(await relaunched.size(of: other) == 64_000_000)
        #expect(log.all.count == 2, "a new address is asked")
    }

    @Test func unknownIsKeptButAFailureOnlyBriefly() async {
        let log = RequestLog()
        let directory = temporaryDirectory()
        let page = Self.probe(log, directory: directory) { _ in
            StubURLProtocol.Response(headers: ["Content-Type": "text/html", "Content-Length": "5000000"])
        }
        #expect(await page.size(of: Self.file) == nil)
        #expect(await page.size(of: Self.file) == nil)
        #expect(await Self.probe(log, directory: directory) { _ in nil }.size(of: Self.file) == nil)
        #expect(log.all.count == 1, "\"unknown\" is kept in memory and on disk")

        let failing = temporaryDirectory()
        let down = Self.probe(log, directory: failing) { _ in StubURLProtocol.Response(status: 503) }
        #expect(await down.size(of: Self.file) == nil)
        #expect(log.all.count == 3, "HEAD, then the GET")
        #expect(await down.size(of: Self.file) == nil)
        #expect(log.all.count == 3, "not asked again right away")

        let back = Self.probe(log, directory: failing) { _ in StubURLProtocol.Response(headers: ["Content-Length": "9000000"]) }
        #expect(await back.size(of: Self.file) == 9_000_000, "a failure isn't written to disk")
    }

    @Test func outcomesOfOneResponse() {
        func response(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
            HTTPURLResponse(url: Self.file, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        #expect(DownloadSizeProbe.verdict(response(200, ["Content-Length": " 1234567 "]), isHead: true) == .size(1_234_567))
        #expect(DownloadSizeProbe.verdict(response(206, ["Content-Range": "bytes 0-0/1234567", "Content-Length": "1"]),
                                          isHead: false) == .size(1_234_567))
        #expect(DownloadSizeProbe.verdict(response(200, [:]), isHead: true) == nil, "the ranged GET asks again")
        #expect(DownloadSizeProbe.verdict(response(404, [:]), isHead: true) == nil)
        #expect(DownloadSizeProbe.verdict(response(404, [:]), isHead: false) == .unknown)
        #expect(DownloadSizeProbe.verdict(response(429, [:]), isHead: false) == .unavailable)
        #expect(DownloadSizeProbe.verdict(response(502, [:]), isHead: false) == .unavailable)
        #expect(DownloadSizeProbe.verdict(response(301, ["Location": "http://example.com/"]), isHead: true) == .unknown)
        #expect(DownloadSizeProbe.verdict(response(200, ["Content-Encoding": "identity", "Content-Length": "200000"]),
                                          isHead: true) == .size(200_000))
    }

    // MARK: Service

    @Test func theServiceAsksForACasksDownloadOnly() async throws {
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("formulae.brew.sh", "/api/cask.json"): return .json(Fixtures.casksJSON)
            case ("formulae.brew.sh", "/api/formula.json"): return .json(Fixtures.formulaeJSON)
            case ("download-installer.cdn.mozilla.net", _):
                return StubURLProtocol.Response(headers: ["Content-Length": "142000000"])
            default: return .notFound
            }
        }
        let service = LiveCatalogService(cacheDirectory: temporaryDirectory(), session: session, seed: { .none })
        let snapshot = try await service.loadSnapshot(Fixtures.input(cli: true), policy: .preferCache)
        let firefox = try #require(snapshot.app(.cask("firefox")))
        #expect(await service.downloadSize(for: firefox) == 142_000_000)
        let probes = log.all.filter { $0.url?.host() == "download-installer.cdn.mozilla.net" }
        #expect(probes.map(\.httpMethod) == ["HEAD"])
        #expect(probes.first?.url?.lastPathComponent == "Firefox 160.0.dmg")

        let jq = try #require(snapshot.app(.formula("jq")))
        let before = log.all.count
        #expect(await service.downloadSize(for: jq) == nil, "a formula's source archive isn't what gets installed")
        #expect(log.all.count == before)
    }
}
