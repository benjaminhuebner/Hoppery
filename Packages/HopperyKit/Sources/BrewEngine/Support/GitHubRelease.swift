//
//  GitHubRelease.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.08.26.
//

import BrewCore
import Foundation

/// The subset of the GitHub "latest release" API response we use.
struct GitHubRelease: Decodable, Sendable, Hashable {
    struct Asset: Decodable, Sendable, Hashable {
        let name: String
        let browserDownloadURL: URL
        let size: Int64?
        /// e.g. "sha256:f5dae5…"
        let digest: String?

        enum CodingKeys: String, CodingKey {
            case name, size, digest
            case browserDownloadURL = "browser_download_url"
        }

        /// Hex SHA-256 from `digest`, if it is a well-formed sha256 digest.
        var sha256: String? {
            guard let digest, digest.lowercased().hasPrefix("sha256:") else { return nil }
            let hex = digest.dropFirst("sha256:".count).lowercased()
            guard hex.count == 64, hex.allSatisfy(\.isHexDigit) else { return nil }
            return String(hex)
        }
    }

    let tagName: String
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case assets
        case tagName = "tag_name"
    }

    /// Tag without a leading "v" (e.g. "v0.4.2" → "0.4.2").
    var version: String {
        tagName.hasPrefix("v") || tagName.hasPrefix("V") ? String(tagName.dropFirst()) : tagName
    }

    func asset(named name: String) -> Asset? { assets.first { $0.name == name } }

    static func latest(repository: String) async throws -> GitHubRelease {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw BrewError.notFound(repository)
        }
        let data = try await Downloader.data(from: url, accept: "application/vnd.github+json")
        do {
            return try JSONDecoder.brew.decode(GitHubRelease.self, from: data)
        } catch {
            throw BrewError.network(String(localized: "Couldn’t read the latest version from GitHub. Try again later.",
                                           bundle: #bundle))
        }
    }
}
