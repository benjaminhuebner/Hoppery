//
//  ReadmeDescriptionTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 20.09.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

struct ReadmeDescriptionTests {
    private let base = URL(string: "https://raw.githubusercontent.com/acme/clipper/HEAD/README.md")!

    private func describe(_ readme: String, names: [String] = ["Clipper", "clipper"]) -> String? {
        ReadmeDescription.markdown(from: readme, base: base, names: names)
    }

    @Test func keepsWhatTheAppIsAndLeavesOutWhatDevelopersNeed() throws {
        let readme = """
        <p align="center">
          <img src="docs/icon.png" width="128">
          <h1 align="center">Clipper</h1>
          <p align="center">A clipboard manager that remembers everything you copy.</p>
        </p>

        [![Build](https://github.com/acme/clipper/actions/workflows/ci.yml/badge.svg)](https://github.com/acme/clipper/actions) [![Downloads](https://img.shields.io/github/downloads/acme/clipper/total.svg)](https://github.com/acme/clipper/releases)

        English | [简体中文](README.zh.md) | [日本語](README.ja.md)

        Clipper keeps a history of what you copy and lets you paste any of it again with a shortcut. It's fast, :rocket:
        private and *lives in your menu bar*.

        ## Features :sparkles:

        - Search the history as you type
        - Pin snippets you use often
          - Pins sync with [iCloud](https://www.apple.com/icloud/)
        - Ignore copies from [password managers](docs/privacy.md#managers)

        ![Main window](docs/main.png)

        ## Installation

        ```sh
        brew install --cask clipper
        ```

        ### From source

        Run `make` in the folder.

        ## Usage

        Press <kbd>⌘</kbd><kbd>⇧</kbd><kbd>V</kbd> to open the history. See the [manual][manual] for more.

        | Shortcut | Action |
        |----------|--------|
        | ⌘⇧V | Open |

        ## Contributing

        Pull requests are welcome.

        ## License

        MIT

        [manual]: https://clipper.example.com/manual
        """
        let text = try #require(describe(readme))
        #expect(text.hasPrefix("A clipboard manager that remembers everything you copy."))
        #expect(text.contains("Clipper keeps a history of what you copy"))
        #expect(text.contains("**Features**"), "section titles become bold lines, without their emoji")
        #expect(text.contains("• Search the history as you type"))
        #expect(text.contains("    • Pins sync with [iCloud](https://www.apple.com/icloud/)"), "nested bullets keep a level")
        #expect(text.contains("[password managers](https://github.com/acme/clipper/blob/HEAD/docs/privacy.md#managers)"),
                "a link into the repository points at its page on GitHub")
        #expect(text.contains("**Usage**"))
        #expect(text.contains("Press ⌘⇧V to open the history. See the [manual](https://clipper.example.com/manual) for more."))
        for left in ["Installation", "brew install", "From source", "make", "Contributing", "Pull requests", "License",
                     "MIT", "badge", "shields.io", "简体中文", ":rocket:", ":sparkles:", "main.png", "icon.png", "Shortcut",
                     "<p", "<h1"] {
            #expect(!text.contains(left), "“\(left)” is left out of: \(text)")
        }
        #expect(!text.contains("# Clipper") && !text.hasPrefix("Clipper\n"), "the title that is the app's name is left out")
    }

    @Test func setextTitlesAndSubsectionsOfALeftOutSection() throws {
        let readme = """
        Clipper
        =======

        Clipper is a small menu bar app that keeps everything you copy, so you can find and paste it again later on.

        Building
        --------

        You need Xcode.

        ### Requirements for building

        macOS 14 SDK.

        Why
        ---

        Because the system clipboard only remembers the last thing you copied, and that is rarely enough.
        """
        let text = try #require(describe(readme))
        #expect(text.hasPrefix("Clipper is a small menu bar app"))
        #expect(!text.contains("Xcode") && !text.contains("SDK"), "a left-out section takes its subsections with it")
        #expect(text.contains("**Why**\nBecause the system clipboard"))
    }

    @Test func aSectionWithOnlySubsectionsShowsTheSubsectionTitle() throws {
        let readme = """
        # Clipper

        Clipper is a small menu bar app that keeps everything you copy, so you can find and paste it again later.

        ## Features

        ### Menu bar

        It lives in the menu bar and opens with a shortcut from anywhere, also in full screen apps.
        """
        let text = try #require(describe(readme))
        #expect(text.contains("**Menu bar**\nIt lives in the menu bar"))
        #expect(!text.contains("**Features**"))
    }

    @Test func aLinkRowWithUnquotedAddressesIsLeftOut() throws {
        let readme = """
        <table>
          <tr>
            <th><a href=https://clipper.example.com/>Website&nbsp;↗</a></th>
            <td><a href='https://github.com/acme/clipper/issues'>Help &amp; Feedback</a></td>
            <td><a href=https://github.com/acme/clipper/releases>Releases</a></td>
          </tr>
        </table>

        Clipper is a small menu bar app that keeps everything you copy, so you can find and paste it again later.
        """
        let text = try #require(describe(readme))
        #expect(text == "Clipper is a small menu bar app that keeps everything you copy, so you can find and paste it again later.")
    }

    @Test func aReadmeThatSaysTooLittleGivesNothing() {
        #expect(describe("# Clipper\n\nA clipboard manager.\n\n## Install\n\n`brew install clipper`") == nil)
        #expect(describe("") == nil)
    }

    @Test func longReadmesEndAtAParagraph() throws {
        let paragraph = String(repeating: "Clipper keeps what you copy. ", count: 20)
        let readme = (0..<40).map { _ in paragraph }.joined(separator: "\n\n")
        let text = try #require(describe(readme))
        #expect(text.count <= ReadmeDescription.maxCharacters)
        #expect(text.hasSuffix("copy."), "cut at the end of a paragraph")
    }

    @Test func plainTitles() {
        #expect(ReadmeDescription.plainTitle("✨ Features :sparkles:") == "Features")
        #expect(ReadmeDescription.plainTitle("[Usage](#usage)") == "Usage")
        #expect(ReadmeDescription.isDeniedSection("🚀 Installation"))
        #expect(ReadmeDescription.isDeniedSection("Building from Source"))
        #expect(ReadmeDescription.isDeniedSection("Support"))
        #expect(!ReadmeDescription.isDeniedSection("Supported file types"))
        #expect(!ReadmeDescription.isDeniedSection("Features"))
        #expect(!ReadmeDescription.isDeniedSection("Keyboard Shortcuts"))
        for french in ["Installation", "Compilation", "Contribuer", "Licence", "Remerciements", "Dépannage",
                       "Captures d’écran", "Désinstallation", "Foire aux questions"] {
            #expect(ReadmeDescription.isDeniedSection(french), "\(french)")
        }
        for french in ["Fonctionnalités", "Raccourcis clavier", "Capture de fenêtre", "Données"] {
            #expect(!ReadmeDescription.isDeniedSection(french), "\(french)")
        }
    }

    @Test func releaseNotesLoseImagesAndHTML() {
        let body = """
        ## What's new
        <img width="600" src="https://github.com/user-attachments/assets/123">
        - Faster startup <br> on Intel Macs
        - [Fixed](https://github.com/acme/clipper/pull/12) a crash ![gif](https://example.com/a.gif)
        https://github.com/user-attachments/assets/4f3a2b1c-video
        """
        let notes = ReadmeDescription.releaseMarkdown(body)
        #expect(!notes.contains("<img") && !notes.contains("a.gif") && !notes.contains("user-attachments"))
        #expect(notes.contains("- Faster startup \n on Intel Macs"))
        #expect(notes.contains("[Fixed](https://github.com/acme/clipper/pull/12) a crash"))
    }
}

struct RepositoryScreenshotsTests {
    private func entry(_ path: String, size: Int = 300_000) -> GitHubClient.TreeEntry {
        GitHubClient.TreeEntry(path: path, type: "blob", size: size)
    }

    @Test func picksScreenshotsAndSkipsIconsTestsAndOtherLanguages() {
        let entries = [
            entry("Clipper/Assets.xcassets/AppIcon.appiconset/icon_512.png"),
            entry("docs/logo.png"),
            entry("ClipperTests/__Snapshots__/MainView.png"),
            entry("Clipper/Preview Content/Preview Assets.xcassets/screenshot.png"),
            entry("fastlane/screenshots/de-DE/1_main.png"),
            entry("fastlane/screenshots/en-US/2_settings.png"),
            entry("fastlane/screenshots/en-US/1_main.png"),
            entry("Screenshots/Screenshot 2.png"),
            entry("Screenshots/Screenshot 1.png"),
            entry("Screenshots/Screenshot-dark.png"),
            entry("docs/images/main-window.png"),
            entry("docs/images/architecture.png"),
            entry("Sources/Clipper/Resources/background.png"),
            entry("screenshots/tiny.png", size: 2_000),
            GitHubClient.TreeEntry(path: "screenshots", type: "tree", size: nil),
            entry("README.md"),
        ]
        let paths = RepositoryScreenshots.candidates(in: entries)
        #expect(paths.prefix(4) == ["fastlane/screenshots/en-US/1_main.png", "fastlane/screenshots/en-US/2_settings.png",
                                    "Screenshots/Screenshot 1.png", "Screenshots/Screenshot 2.png"])
        #expect(paths.contains("Screenshots/Screenshot-dark.png"))
        #expect(paths.firstIndex(of: "Screenshots/Screenshot-dark.png")! > paths.firstIndex(of: "Screenshots/Screenshot 2.png")!,
                "a dark copy after the light ones")
        #expect(paths.contains("docs/images/main-window.png"), "an app picture in the docs")
        for skipped in ["Clipper/Assets.xcassets/AppIcon.appiconset/icon_512.png", "docs/logo.png",
                        "ClipperTests/__Snapshots__/MainView.png",
                        "Clipper/Preview Content/Preview Assets.xcassets/screenshot.png",
                        "fastlane/screenshots/de-DE/1_main.png", "docs/images/architecture.png",
                        "Sources/Clipper/Resources/background.png", "screenshots/tiny.png", "README.md"] {
            #expect(!paths.contains(skipped), "\(skipped) is skipped")
        }
    }

    @Test func rawAddressesKeepSpacesAndFolders() {
        let repository = GitHubRepository(owner: "acme", name: "clipper")
        #expect(repository.rawFileURL("Screenshots/Screenshot 1.png")?.absoluteString
            == "https://raw.githubusercontent.com/acme/clipper/HEAD/Screenshots/Screenshot%201.png")
    }
}

struct GitHubReleaseListTests {
    @Test func historyAndLatestReleaseFromOneList() throws {
        let json = #"""
        [{"tag_name":"v3.1.0-beta.1","prerelease":true,"body":"Try it","published_at":"2026-09-14T00:00:00Z"},
         {"tag_name":"draft","draft":true},
         {"tag_name":"v3.0.0","name":"Clipper 3","body":"## New\n- Pins <img src=\"x.png\">","published_at":"2026-09-05T00:00:00Z","html_url":"https://github.com/acme/clipper/releases/tag/v3.0.0"},
         {"tag_name":"v2.9.0","name":"v2.9.0","body":"","published_at":"2026-08-05T00:00:00Z"}]
        """#
        let releases = try JSONDecoder.brew.decode([GitHubClient.Release].self, from: Data(json.utf8))
        var info = GitHubInfo(repository: URL(string: "https://github.com/acme/clipper")!)
        GitHubClient.apply(releases, to: &info)
        #expect(info.releases.map(\.tag) == ["v3.0.0", "v2.9.0"])
        #expect(info.releases.first?.name == "Clipper 3")
        #expect(info.releases.last?.name == nil, "a title that only repeats the tag isn't kept")
        #expect(info.releases.first?.notes == "## New\n- Pins", "images are left out of the notes")
        #expect(info.releases.last?.notes == nil)
        #expect(info.releases.first?.url?.absoluteString == "https://github.com/acme/clipper/releases/tag/v3.0.0")
        #expect(info.releaseVersion == "v3.0.0")
        #expect(info.releaseNotes == "New\n• Pins")
    }
}
