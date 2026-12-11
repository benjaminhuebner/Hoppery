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

    @Test func referenceLinksFindTheirDefinitions() throws {
        let readme = """
        Clipper keeps a history of everything you copy, so nothing you copied an hour ago is lost. Read the
        [manual][Docs] and the [release  notes][] to see what it can do, or the [roadmap][plans] for what comes next.

        [docs]: <https://clipper.example.com/manual> "The manual"
           [Release Notes]: https://clipper.example.com/releases
        [^1]: A footnote is not a link.
        """
        let text = try #require(describe(readme))
        #expect(text.contains("[manual](https://clipper.example.com/manual)"), "the label matches without its case")
        #expect(text.contains("[release notes](https://clipper.example.com/releases)"), "an indented definition")
        #expect(text.contains("[roadmap][plans]"), "without a definition it stays text")
        #expect(describe(readme.replacingOccurrences(of: "\n", with: "\r\n")) == text, "Windows line endings")
    }

    @Test func fencesCloseWithTheirOwnMarker() {
        var fence = MarkdownFence()
        let lines: [(Substring, MarkdownFence.Line)] = [
            ("Text", .text),
            ("```swift", .code),
            ("let a = 1", .code),
            ("~~~", .code),
            ("``` swift", .code),
            ("````", .closing),
            ("After", .text),
            ("  ~~~~ sh", .code),
            ("~~~", .code),
            ("~~~~~  ", .closing),
            ("``", .text),
        ]
        for (line, expected) in lines {
            #expect(fence.classify(line) == expected, "\(line)")
        }
    }

    @Test func codeBlocksAreLeftOutOfTheDescription() throws {
        let readme = """
        Clipper keeps a history of everything you copy, so nothing you copied an hour ago is lost.

        ~~~sh
        clipper --paste 3
        ```
        ~~~

        Every entry can be pinned, searched and pasted again with a shortcut you choose.

            clipper --indented-code

        It works with text, pictures and files alike.
        """
        let text = try #require(describe(readme))
        #expect(text.contains("lost.") && text.contains("Every entry can be pinned") && text.contains("pictures and files"))
        #expect(!text.contains("--paste") && !text.contains("--indented-code") && !text.contains("~~~"))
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
