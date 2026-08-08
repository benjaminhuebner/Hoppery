//
//  IconFinderTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Synchronization
import Testing

/// The icon of an app the catalog has none for (a tap package), found on the app's own pages: its GitHub README,
/// then its homepage (`IconFinder`, `LiveArtworkService`).
@Suite("Icons from an app's own pages")
struct IconFinderTests {
    /// The top of a real README.
    static let readme = #"""
    <div align="center">

    <img src="Docs/icon.png" width="128" alt="Smuggler app icon">

    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="Docs/title-dark.png">
      <img src="Docs/title-light.png" alt="Smuggler" height="44">
    </picture>

    [![License: MIT](https://img.shields.io/badge/License-MIT-yellow?style=flat-square)](LICENSE)

    </div>

    <img src="Docs/demo.webp" width="100%" alt="Four downloaded files are dragged into the Smuggler window.">
    """#
    static let readmeBase = URL(string: "https://raw.githubusercontent.com/benjaminhuebner/Smuggler/HEAD/README.md")!
    static let repository = URL(string: "https://github.com/benjaminhuebner/Smuggler")!
    static let homepage = URL(string: "https://smuggler.benjaminhuebner.com/")!
    static let homepageHTML = #"""
    <html><head><meta property="og:image" content="https://smuggler.benjaminhuebner.com/assets/img/og-icon.png">
    <link rel="icon" href="/favicon.ico" sizes="any">
    <link rel="icon" href="/assets/img/favicon-96.png" type="image/png" sizes="96x96">
    <link rel="apple-touch-icon" href="/assets/img/apple-touch-icon.png"></head><body></body></html>
    """#

    @Test func theReadmesIconIsTheImageItCallsOne() {
        #expect(ReadmeImages.iconCandidates(in: Self.readme, base: Self.readmeBase).map(\.absoluteString)
            == ["https://raw.githubusercontent.com/benjaminhuebner/Smuggler/HEAD/Docs/icon.png"])
        // By its file name, by what the README says about it, never a badge, an SVG or a banner.
        let other = #"""
        ![Build](https://img.shields.io/badge/build-passing-green)
        <img src="art/mark.png" alt="App logo" width="96">
        ![logo](assets/logo.svg)
        <img src="assets/AppIcon.png" width="900">
        ![screenshot](shots/main.png)
        """#
        let base = URL(string: "https://raw.githubusercontent.com/acme/IconKit/HEAD/README.md")!
        #expect(ReadmeImages.iconCandidates(in: other, base: base).map(\.lastPathComponent) == ["mark.png"],
                "the repository's own name (IconKit) says nothing about a file")
        // What is an icon is no screenshot, and the other way round.
        #expect(ReadmeImages.candidates(in: Self.readme, base: Self.readmeBase).map(\.url.lastPathComponent)
            == ["title-light.png", "demo.webp"])
    }

    @Test func aPagesTouchIconsAreItsOwn() {
        let head = HTMLHead.parse(Self.homepageHTML)
        #expect(head.touchIcons == ["/assets/img/apple-touch-icon.png"])
        #expect(head.iconLinks.count == 3)
    }

    @Test func onlyASquarePictureIsAnIcon() {
        #expect(IconFinder.isIcon(TestImages.png(width: 512, height: 512)))
        #expect(IconFinder.isIcon(TestImages.png(width: 180, height: 180)))
        #expect(!IconFinder.isIcon(TestImages.png(width: 96, height: 96)), "a favicon")
        #expect(!IconFinder.isIcon(TestImages.png(width: 1200, height: 630)), "a share card")
        #expect(!IconFinder.isIcon(Data("<html>".utf8)))
    }

    private func request(pages: [URL]) -> ArtworkRequest {
        ArtworkRequest(appID: .cask("benjaminhuebner/tap/smuggler"), name: "Smuggler", iconPages: pages)
    }

    @Test func theIconComesFromTheReadmeAndIsKept() async {
        let icon = TestImages.png(width: 512, height: 512)
        let log = RequestLog()
        let session = StubURLProtocol.session { request in
            log.record(request)
            switch (request.url?.host() ?? "", request.url?.path() ?? "") {
            case ("raw.githubusercontent.com", "/benjaminhuebner/Smuggler/HEAD/README.md"):
                return StubURLProtocol.Response(body: Data(Self.readme.utf8))
            case ("raw.githubusercontent.com", "/benjaminhuebner/Smuggler/HEAD/Docs/icon.png"):
                return StubURLProtocol.Response(body: icon)
            default: return .notFound
            }
        }
        let directory = temporaryDirectory()
        let artwork = LiveArtworkService(cacheDirectory: directory, session: session)
        #expect(await artwork.iconData(for: request(pages: [Self.repository, Self.homepage])) == icon)
        #expect(log.all.allSatisfy { $0.url?.host() == "raw.githubusercontent.com" },
                "the homepage isn't fetched when the README has the icon")

        // The next launch: neither page is fetched again, the picture comes from the disk.
        let requests = log.all.count
        let next = LiveArtworkService(cacheDirectory: directory, session: session)
        #expect(await next.iconData(for: request(pages: [Self.repository, Self.homepage])) == icon)
        #expect(log.all.count == requests)
    }

    @Test func theHomepagesTouchIconIsNext() async {
        let touch = TestImages.png(width: 180, height: 180)
        let wide = TestImages.png(width: 1200, height: 630)
        let session = StubURLProtocol.session { request in
            switch (request.url?.host() ?? "", request.url?.path() ?? "") {
            // A README whose "logo" is a wide banner, not an icon.
            case ("raw.githubusercontent.com", "/benjaminhuebner/Smuggler/HEAD/README.md"):
                return StubURLProtocol.Response(body: Data(#"<img src="Docs/logo.png" alt="Smuggler">"#.utf8))
            case ("raw.githubusercontent.com", "/benjaminhuebner/Smuggler/HEAD/Docs/logo.png"):
                return StubURLProtocol.Response(body: wide)
            case ("smuggler.benjaminhuebner.com", "/"):
                return StubURLProtocol.Response(headers: ["Content-Type": "text/html"], body: Data(Self.homepageHTML.utf8))
            case ("smuggler.benjaminhuebner.com", "/assets/img/apple-touch-icon.png"):
                return StubURLProtocol.Response(body: touch)
            default: return .notFound
            }
        }
        let artwork = LiveArtworkService(cacheDirectory: temporaryDirectory(), session: session)
        #expect(await artwork.iconData(for: request(pages: [Self.repository, Self.homepage])) == touch)
        // Nothing is looked for without pages: Homebrew's own apps have their icons in the catalog.
        #expect(await artwork.iconData(for: ArtworkRequest(appID: .cask("firefox"), name: "Firefox")) == nil)
    }

    @Test func pagesWithoutAnIconAreNotFetchedAtEveryLaunchButAFailedFetchIsTriedAgain() async {
        let log = RequestLog()
        let status = Mutex(200)
        let session = StubURLProtocol.session { request in
            log.record(request)
            let code = status.withLock { $0 }
            guard code == 200 else { return StubURLProtocol.Response(status: code) }
            return request.url?.host() == "plain.example.com"
                ? StubURLProtocol.Response(headers: ["Content-Type": "text/html"], body: Data("<html><head></head></html>".utf8))
                : .notFound
        }
        let page = URL(string: "https://plain.example.com/")!
        let directory = temporaryDirectory()
        #expect(await LiveArtworkService(cacheDirectory: directory, session: session)
            .iconData(for: request(pages: [page])) == nil)
        #expect(log.all.count == 1)
        #expect(await LiveArtworkService(cacheDirectory: directory, session: session)
            .iconData(for: request(pages: [page])) == nil)
        #expect(log.all.count == 1, "that the page shows none is kept for a day")

        // The server didn't answer: nothing is kept, the next launch asks again.
        status.withLock { $0 = 503 }
        let other = temporaryDirectory()
        _ = await LiveArtworkService(cacheDirectory: other, session: session).iconData(for: request(pages: [page]))
        _ = await LiveArtworkService(cacheDirectory: other, session: session).iconData(for: request(pages: [page]))
        #expect(log.all.count == 3)
    }
}
