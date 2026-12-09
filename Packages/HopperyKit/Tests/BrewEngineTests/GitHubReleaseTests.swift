//
//  GitHubReleaseTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("GitHub releases")
struct GitHubReleaseTests {
    static let hex = "f5dae55ec63149b50f9945fd3431a92e4ebd5614961d88e462563f2a1b7314e1"

    /// The release as the API sends it, with `digest` as the asset's value (no key when nil).
    private func release(tag: String = "7.0.13", digest: String?) throws -> GitHubRelease {
        let digestField = digest.map { #""digest": "\#($0)","# } ?? ""
        let json = """
        {"tag_name": "\(tag)", "assets": [{"name": "Homebrew.pkg", "size": 154292112, \(digestField)
          "browser_download_url": "https://github.com/Homebrew/brew/releases/download/7.0.13/Homebrew.pkg"}]}
        """
        return try JSONDecoder.brew.decode(GitHubRelease.self, from: Data(json.utf8))
    }

    @Test("Release asset digests")
    func releaseDigest() throws {
        let release = try release(digest: "sha256:" + Self.hex)
        #expect(release.version == "7.0.13")
        #expect(release.asset(named: "Homebrew.pkg")?.sha256 == Self.hex)
        // Upper case is read as the same digest, in the lower case the installer compares.
        #expect(try self.release(digest: "SHA256:" + Self.hex.uppercased()).asset(named: "Homebrew.pkg")?.sha256 == Self.hex)

        let tagged = try JSONDecoder.brew.decode(GitHubRelease.self, from: Data(#"{"tag_name": "v0.4.2", "assets": []}"#.utf8))
        #expect(tagged.version == "0.4.2")
    }

    /// Without a well-formed SHA-256 there is nothing to check the download against, so Homebrew isn't installed.
    @Test("A digest that isn't a well-formed SHA-256 counts as none", arguments: [
        nil,
        "sha512:" + String(repeating: "ab", count: 64),
        "sha256:" + String(hex.dropLast()),
        "sha256:" + String(repeating: "g", count: 64),
        hex,
    ])
    func malformedDigest(_ digest: String?) throws {
        #expect(try release(digest: digest).asset(named: "Homebrew.pkg")?.sha256 == nil)
    }
}
