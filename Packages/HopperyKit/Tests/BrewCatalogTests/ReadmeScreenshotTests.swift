//
//  ReadmeScreenshotTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 20.09.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing
import UniformTypeIdentifiers

@Suite("README screenshots")
struct ReadmeScreenshotTests {
    static let base = URL(string: "https://raw.githubusercontent.com/acme/clipper/HEAD/README.md")!

    /// Patterns from real READMEs, trimmed.
    static let readme = #"""
    <!-- <img src="docs/old-screenshot.png"> -->
    <p align="center">
      <img src="https://github.com/user-attachments/assets/fe853809-logo" alt="Logo" width="128">
      <img src=".github/Icon-cropped.png" alt="App icon" align="left"/>
      <img src="docs/Logo.png" alt="Logo">
    </p>

    [![Downloads](https://img.shields.io/github/downloads/acme/clipper/total.svg)](https://github.com/acme/clipper/releases)
    [![Build](https://github.com/acme/clipper/actions/workflows/ci.yml/badge.svg)](https://github.com/acme/clipper/actions)
    ![Coverage](https://codecov.io/gh/acme/clipper/branch/main/graph/badge.svg)
    ![Translation status](https://hosted.weblate.org/widget/clipper/multi-auto.svg)
    <a href="https://apps.apple.com/app/id1"><img src=".github/macos_badge_noborder.png" width="175" alt="Download for macOS"/></a>

    ![Main window](docs/screenshots/main.png "The main window")

    <img width="612" height="810" alt="Portrait" src="https://github.com/user-attachments/assets/c088d1e2-portrait" />
    <IMG SRC="/assets/preferences.png" WIDTH="800px">
    <img width="1200" height="750" alt="Overview" src="https://github.com/user-attachments/assets/9a1b-overview" />

    ```markdown
    ![Not real](docs/in-code-block.png)
    ```

    ![Light](https://github.com/acme/clipper/blob/main/docs/light.png?raw=true#gh-light-mode-only)
    ![Dark](https://github.com/acme/clipper/blob/main/docs/dark.png?raw=true#gh-dark-mode-only)
    ![Again](docs/screenshots/main.png)
    ![Insecure](http://example.com/insecure.png)
    ![Banner](assets/github-banner.png)
    ![Sponsor](https://example.com/sponsors/acme.png)
    ![Spaces](<docs/my shot.png>)
    ![On Apple silicon](docs/apple-silicon.png)
    ![Overview][overview]
    ![Collapsed][]

    [overview]: https://cdn.example.com/overview.jpg "Overview"
    [collapsed]: <https://cdn.example.com/collapsed.webp>
    """#

    @Test func extractsImagesInDocumentOrder() {
        let urls = ReadmeImages.candidates(in: Self.readme, base: Self.base).map(\.url.absoluteString)
        #expect(urls == [
            "https://raw.githubusercontent.com/acme/clipper/HEAD/docs/screenshots/main.png",
            "https://github.com/user-attachments/assets/c088d1e2-portrait",
            "https://raw.githubusercontent.com/acme/clipper/HEAD/assets/preferences.png",
            "https://github.com/user-attachments/assets/9a1b-overview",
            "https://raw.githubusercontent.com/acme/clipper/main/docs/light.png",
            "https://raw.githubusercontent.com/acme/clipper/HEAD/docs/my%20shot.png",
            "https://raw.githubusercontent.com/acme/clipper/HEAD/docs/apple-silicon.png",
            "https://cdn.example.com/overview.jpg",
            "https://cdn.example.com/collapsed.webp",
        ])
    }

    @Test func keepsDeclaredSizes() throws {
        let candidates = ReadmeImages.candidates(in: Self.readme, base: Self.base)
        let preferences = try #require(candidates.first { $0.url.lastPathComponent == "preferences.png" })
        #expect(preferences.declaredWidth == 800)
        #expect(preferences.declaredHeight == nil)
        #expect(preferences.isWorthProbing)
        let portrait = try #require(candidates.first { $0.url.lastPathComponent == "c088d1e2-portrait" })
        #expect(!portrait.isWorthProbing, "612×810 is shown portrait: no download needed")
        let overview = try #require(candidates.first { $0.url.lastPathComponent == "9a1b-overview" })
        #expect(overview.isWorthProbing)
    }

    @Test func declaredSizesSkipIconsAndOddShapes() {
        let url = URL(string: "https://example.com/a.png")!
        #expect(ReadmeImages.Candidate(url: url).isWorthProbing, "no declared size: probe")
        #expect(!ReadmeImages.Candidate(url: url, declaredWidth: 128).isWorthProbing)
        #expect(!ReadmeImages.Candidate(url: url, declaredHeight: 64).isWorthProbing)
        #expect(ReadmeImages.Candidate(url: url, declaredWidth: 392).isWorthProbing, "retina screenshot at half size")
        #expect(!ReadmeImages.Candidate(url: url, declaredWidth: 1200, declaredHeight: 300).isWorthProbing)
        #expect(ReadmeImages.Candidate(url: url, declaredWidth: 1200, declaredHeight: 750).isWorthProbing)
    }

    @Test func resolvesAgainstTheReadmeLocation() {
        // README found through the API in docs/: relative paths stay in docs/, "/" means the repository root.
        let docs = URL(string: "https://raw.githubusercontent.com/acme/clipper/main/docs/README.md")!
        #expect(ReadmeImages.resolve("img/shot.png", base: docs)?.absoluteString
                == "https://raw.githubusercontent.com/acme/clipper/main/docs/img/shot.png")
        #expect(ReadmeImages.resolve("../media/shot.png", base: docs)?.absoluteString
                == "https://raw.githubusercontent.com/acme/clipper/main/media/shot.png")
        #expect(ReadmeImages.resolve("/media/shot.png", base: docs)?.absoluteString
                == "https://raw.githubusercontent.com/acme/clipper/main/media/shot.png")
        #expect(ReadmeImages.resolve("//cdn.example.com/a.png", base: docs)?.absoluteString == "https://cdn.example.com/a.png")
        #expect(ReadmeImages.resolve("https://cdn.example.com/a.png?w=1&amp;h=2", base: docs)?.absoluteString
                == "https://cdn.example.com/a.png?w=1&h=2")
        #expect(ReadmeImages.resolve("https://github.com/acme/clipper/raw/main/shot.png", base: docs)?.absoluteString
                == "https://raw.githubusercontent.com/acme/clipper/main/shot.png")
        #expect(ReadmeImages.resolve("#section", base: docs) == nil)
        #expect(ReadmeImages.resolve("data:image/png;base64,AAAA", base: docs) == nil)
        #expect(ReadmeImages.resolve("file:///etc/hosts", base: docs) == nil)
    }

    @Test func ignoresImagesInCodeAndComments() {
        let text = """
        ~~~~
        ![a](in-tilde-fence.png)
        ```
        still code ![b](still-code.png)
        ~~~~
        <!-- ![c](comment.png)
        -->
        ![d](real.png)
        """
        #expect(ReadmeImages.candidates(in: text, base: Self.base).map(\.url.lastPathComponent) == ["real.png"])
    }

    @Test func toleratesBrokenMarkup() {
        let text = "![unterminated](docs/a.png\n\n![ok](docs/b.png) <img src= > <img alt='x'> <imgur> ![x] [y]: z ![]("
        #expect(ReadmeImages.candidates(in: text, base: Self.base).map(\.url.lastPathComponent) == ["b.png"])
    }

    @Test func hostileMarkupIsScannedInBoundedTime() {
        // Unclosed brackets, parentheses and quotes must not send the scan to the end of the README from every start.
        let hostile = [
            String(repeating: "![", count: 32 * 1024),
            String(repeating: "![a](", count: 13 * 1024),
            String(repeating: "<img \"", count: 11 * 1024),
        ].joined(separator: "\n") + "\n\n![ok](docs/after.png)"
        let start = Date()
        let names = ReadmeImages.candidates(in: hostile, base: Self.base).map(\.url.lastPathComponent)
        #expect(Date().timeIntervalSince(start) < 20, "scanning is bounded per image")
        #expect(names == ["after.png"])
    }

    @Test func skipsLocalNetworkHosts() {
        for source in ["https://localhost/a.png", "https://192.168.1.10/a.png", "https://[::1]/a.png",
                       "https://nas.local/a.png", "https://10.0.0.1:8443/a.png"] {
            #expect(ReadmeImages.resolve(source, base: Self.base) == nil, "\(source)")
        }
        #expect(ReadmeImages.resolve("https://cdn.example.com/a.png", base: Self.base) != nil)
    }

    @Test func recognizesDecoration() {
        func decoration(_ string: String) -> Bool { ScreenshotHeuristics.isLikelyDecoration(URL(string: string)!) }
        #expect(decoration("https://img.shields.io/badge/platform-macOS-blue.png"))
        #expect(decoration("https://badgen.net/github/release/a/b"))
        #expect(decoration("https://travis-ci.org/a/b.png?branch=main"))
        #expect(decoration("https://example.com/assets/AppIcon-1024.png"))
        #expect(decoration("https://example.com/img/icon_256.png"))
        #expect(decoration("https://example.com/brand/logotype.png"))
        #expect(decoration("https://example.com/img/favicon.png"))
        #expect(decoration("https://example.com/readme-banner.jpg"))
        #expect(decoration("https://example.com/screens/main.svg"))
        #expect(decoration("https://avatars.githubusercontent.com/u/1?v=4"))
        #expect(!decoration("https://example.com/screens/main-window.png"))
        #expect(!decoration("https://example.com/screens/apple-silicon.png"))
        #expect(!decoration("https://raw.githubusercontent.com/acme/IconKit/HEAD/docs/editor.png"),
                "the repository's own name isn't held against it")
        #expect(!decoration("https://github.com/acme/IconKit/assets/1234/5f2a-9c1d.png"),
                "nor in a repository attachment URL")
        #expect(decoration("https://github.com/acme/clipper/assets/1234/app-icon.png"))
        #expect(ScreenshotHeuristics.pathWords("/img/AppIcon-1024.png") == ["img", "app", "icon", "png"])
    }

    @Test func acceptsOnlyLandscapeScreenshotFormats() throws {
        func accepted(_ data: Data) throws -> Bool {
            ScreenshotHeuristics.isReadmeScreenshot(try #require(ScreenshotHeuristics.imageInfo(of: data)))
        }
        #expect(try accepted(TestImages.png(width: 1280, height: 800)))
        #expect(try accepted(TestImages.encoded(.jpeg, width: 1440, height: 900)))
        #expect(try accepted(TestImages.encoded(.gif, width: 800, height: 500)))
        #expect(try accepted(TestImages.png(width: 704, height: 640)), "1.1 is the lower bound")
        #expect(try !accepted(TestImages.png(width: 600, height: 400)), "narrower than 640 px")
        #expect(try !accepted(TestImages.png(width: 1000, height: 1000)), "square")
        #expect(try !accepted(TestImages.png(width: 1200, height: 1600)), "portrait")
        #expect(try !accepted(TestImages.png(width: 2600, height: 1000)), "wider than 2.4:1")
        #expect(try !accepted(TestImages.encoded(.tiff, width: 1280, height: 800)), "not a web format")
    }

    // MARK: Finder

    @Test func probesEachImageOnceAndCaches() async throws {
        let log = RequestLog()
        let wide = TestImages.png(width: 1280, height: 800)
        var readme = "![square](docs/square.png)\n![main](docs/main.png)\n![copy](docs/main-copy.png)\n"
        var shots: [String: Data] = [:]
        for index in 0..<8 {
            readme += "![shot \(index)](docs/shot\(index).png)\n"
            shots["shot\(index).png"] = TestImages.png(width: 1300 + index, height: 800)
        }
        let square = TestImages.png(width: 900, height: 900)
        let session = StubURLProtocol.session { [readme, shots] request in
            log.record(request)
            guard let url = request.url, url.host() == "raw.githubusercontent.com" else { return .notFound }
            switch url.lastPathComponent {
            case "README.md": return StubURLProtocol.Response(body: Data(readme.utf8))
            case "square.png": return StubURLProtocol.Response(body: square)
            case "main.png", "main-copy.png": return StubURLProtocol.Response(body: wide)
            case "shot2.png": return StubURLProtocol.Response(status: 503)
            default: return shots[url.lastPathComponent].map { StubURLProtocol.Response(body: $0) } ?? .notFound
            }
        }
        let directory = temporaryDirectory()
        let finder = ReadmeScreenshotFinder(session: session, github: GitHubClient(session: session),
                                            directory: directory)
        let repository = GitHubRepository(owner: "acme", name: "clipper")
        let raw = await finder.fetchRawReadme(repository)
        guard case .found(let urls, let complete) = await finder.screenshots(for: repository, readme: raw) else {
            Issue.record("expected screenshots"); return
        }
        #expect(urls.map(\.lastPathComponent) == ["main.png", "shot0.png", "shot1.png", "shot3.png", "shot4.png", "shot5.png"],
                "square and duplicate dropped, a failing image skipped, at most 6")
        #expect(complete, "found enough despite one failure")
        let paths = log.all.compactMap(\.url?.lastPathComponent)
        #expect(Set(paths).count == paths.count, "every file downloaded at most once")
        #expect(!paths.contains("shot7.png"), "stops once six are found")
        #expect(!log.all.contains { $0.url?.host() == "api.github.com" })

        let before = log.all.count
        #expect(finder.cached(repository)?.map(\.lastPathComponent) == urls.map(\.lastPathComponent))
        #expect(log.all.count == before)
    }

    @Test func fallsBackToTheReadmeAPIOnlyForExistingRepositories() async throws {
        let log = RequestLog()
        let wide = TestImages.png(width: 1280, height: 800)
        let markdown = "# Clipper\n\n![Main](img/main.png)\n"
        let readmeJSON = #"{"name":"readme.md","path":"docs/readme.md","encoding":"base64","content":"\#(Data(markdown.utf8).base64EncodedString())","download_url":"https://raw.githubusercontent.com/acme/clipper/main/docs/readme.md"}"#
        let session = StubURLProtocol.session { request in
            log.record(request)
            guard let url = request.url else { return nil }
            switch (url.host() ?? "", url.path()) {
            case ("raw.githubusercontent.com", "/acme/clipper/main/docs/img/main.png"): return StubURLProtocol.Response(body: wide)
            case ("api.github.com", "/repos/acme/clipper/readme"): return .json(readmeJSON)
            default: return .notFound
            }
        }
        let directory = temporaryDirectory()
        let finder = ReadmeScreenshotFinder(session: session, github: GitHubClient(session: session),
                                            directory: directory)
        let repository = GitHubRepository(owner: "acme", name: "clipper")
        let raw = await finder.fetchRawReadme(repository)
        #expect(raw == .missing)

        let missing = await finder.resolveReadme(raw, for: repository, repositoryStatus: .missing)
        #expect(await finder.screenshots(for: repository, readme: missing) == .found([], complete: true))
        let unknown = await finder.resolveReadme(raw, for: repository, repositoryStatus: .unavailable)
        #expect(await finder.screenshots(for: repository, readme: unknown) == .unavailable)
        #expect(log.count(path: "/repos/acme/clipper/readme") == 0, "no API request for a missing or unknown repository")

        let info = GitHubInfo(repository: URL(string: "https://github.com/acme/clipper")!)
        let resolved = await finder.resolveReadme(raw, for: repository, repositoryStatus: .found(info, complete: true))
        let outcome = await finder.screenshots(for: repository, readme: resolved)
        #expect(outcome == .found([URL(string: "https://raw.githubusercontent.com/acme/clipper/main/docs/img/main.png")!],
                                  complete: true))
        #expect(log.count(path: "/repos/acme/clipper/readme") == 1)
    }

    @Test func offlineImagesAreRetriedLater() async throws {
        let session = StubURLProtocol.session { request in
            guard let url = request.url else { return nil }
            if url.lastPathComponent == "README.md" { return StubURLProtocol.Response(body: Data("![a](a.png)".utf8)) }
            return nil  // offline for images
        }
        let directory = temporaryDirectory()
        let finder = ReadmeScreenshotFinder(session: session, github: GitHubClient(session: session),
                                            directory: directory)
        let repository = GitHubRepository(owner: "acme", name: "clipper")
        let outcome = await finder.screenshots(for: repository, readme: await finder.fetchRawReadme(repository))
        #expect(outcome == .found([], complete: false))
        #expect(finder.cached(repository) == nil, "an incomplete answer isn't cached")
    }
}
