//
//  GitHubLinksTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import Foundation
import Testing
@testable import BrewCore

/// Release notes shorten GitHub's addresses of pull requests, issues, commits and comparisons.
struct GitHubLinksTests {
    @Test func pullRequestBecomesItsNumber() {
        let line = "• Keep snap previews translucent by @someone in https://github.com/rxhanson/Rectangle/pull/1898"
        #expect(GitHubLinks.shortened(line) == "• Keep snap previews translucent by @someone in #1898")
        #expect(GitHubLinks.linked(line)
            == "• Keep snap previews translucent by @someone in [#1898](https://github.com/rxhanson/Rectangle/pull/1898)")
    }

    @Test func issueCommitAndComparison() {
        #expect(GitHubLinks.shortened("Fixes https://github.com/a/b/issues/12#issuecomment-3") == "Fixes #12")
        #expect(GitHubLinks.shortened("See https://github.com/a/b/commit/0123456789abcdef") == "See 0123456")
        #expect(GitHubLinks.shortened("Full Changelog: https://github.com/a/b/compare/v2.0.3...v2.0.4")
            == "Full Changelog: v2.0.3…v2.0.4")
    }

    @Test func linksThatAlreadyHaveATextStay() {
        let markdown = "In [this change](https://github.com/a/b/pull/7) and <https://github.com/a/b/pull/8>."
        #expect(GitHubLinks.linked(markdown) == markdown)
        #expect(GitHubLinks.shortened("Read https://example.com/notes") == "Read https://example.com/notes")
    }

    @Test func plainReleaseNotesUseTheShortForm() {
        let raw = "## What's Changed\n* Fix by @x in https://github.com/a/b/pull/42\n"
        #expect(PlainText.releaseNotes(raw) == "What's Changed\n• Fix by @x in #42")
    }
}

/// A release's notes as the version history shows them.
struct ReleaseMarkdownTests {
    @Test func headingsRulesCommentsAndBookkeepingGo() {
        let raw = "## What's Changed\r\n<!-- Release notes generated -->\r\n* Faster search (#1448)\r\n"
            + "- [x] Dark mode for the editor (#12, #13)\n+ Fixes a crash\n---\n\n\n**Thanks** to everyone\n<!-- never closed"
        #expect(ReleaseNotes.markdown(raw) == """
            What's Changed

            • Faster search
            • Dark mode for the editor
            • Fixes a crash

            **Thanks** to everyone
            """)
    }

    @Test func pullRequestLinksBecomeShortLinks() {
        #expect(ReleaseNotes.markdown("* Fix in https://github.com/a/b/pull/42")
            == "• Fix in [#42](https://github.com/a/b/pull/42)")
    }
}

/// What an update row shows of a release's notes, and when the notes are only a link.
struct ReleaseNotesTests {
    @Test func excerptDropsHeadingsAndBoilerplate() throws {
        let raw = """
            ## What's Changed
            * Fixed a crash by @x in https://github.com/a/b/pull/42
            * Faster startup

            **Full Changelog**: https://github.com/a/b/compare/v1.0...v1.1
            """
        let notes = try #require(ReleaseNotes.cleaned(raw))
        #expect(notes.full == "What's Changed\n• Fixed a crash by @x in #42\n• Faster startup\n\nFull Changelog: v1.0…v1.1")
        #expect(notes.excerpt == "• Fixed a crash by @x in #42\n• Faster startup")
        #expect(ReleaseNotes.onlyLink(notes.full) == nil)
    }

    @Test func notesWithNothingToReadAreNil() {
        #expect(ReleaseNotes.cleaned(nil) == nil)
        #expect(ReleaseNotes.cleaned("## What's Changed\n**Full Changelog**: https://github.com/a/b/compare/v1...v2") == nil)
    }

    @Test(arguments: [
        "https://obsidian.md/changelog/2026-01-01/",
        "<https://obsidian.md/changelog/2026-01-01/>",
        "[Changelog](https://obsidian.md/changelog/2026-01-01/)",
    ])
    func notesThatAreOnlyALink(_ notes: String) {
        #expect(ReleaseNotes.onlyLink(notes) == URL(string: "https://obsidian.md/changelog/2026-01-01/"))
    }

    @Test func updateRowNotesThatAreOnlyALink() throws {
        let notes = try #require(ReleaseNotes.cleaned("https://obsidian.md/changelog/2026-01-01/\n"))
        #expect(ReleaseNotes.onlyLink(notes.full) == URL(string: "https://obsidian.md/changelog/2026-01-01/"))
    }
}
