//
//  GitHubReleaseTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

@testable import BrewEngine
import Foundation
import Testing

@Suite("GitHub releases")
struct GitHubReleaseTests {
    @Test("Release asset digests")
    func releaseDigest() throws {
        let json = """
        {"tag_name": "7.0.13", "assets": [{"name": "Homebrew.pkg", "size": 154292112,
          "digest": "sha256:f5dae55ec63149b50f9945fd3431a92e4ebd5614961d88e462563f2a1b7314e1",
          "browser_download_url": "https://github.com/Homebrew/brew/releases/download/7.0.13/Homebrew.pkg"}]}
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(json.utf8))
        #expect(release.version == "7.0.13")
        #expect(release.asset(named: "Homebrew.pkg")?.sha256 == "f5dae55ec63149b50f9945fd3431a92e4ebd5614961d88e462563f2a1b7314e1")

        let tagged = try JSONDecoder().decode(GitHubRelease.self, from: Data(#"{"tag_name": "v0.4.2", "assets": []}"#.utf8))
        #expect(tagged.version == "0.4.2")
    }
}
