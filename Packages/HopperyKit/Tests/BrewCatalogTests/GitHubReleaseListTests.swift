//
//  GitHubReleaseListTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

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
