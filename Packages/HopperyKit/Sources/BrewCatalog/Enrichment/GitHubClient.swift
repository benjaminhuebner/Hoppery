//
//  GitHubClient.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.09.26.
//

import BrewCore
import Foundation
import Synchronization

/// `owner/name` of a GitHub repository.
struct GitHubRepository: Hashable, Sendable {
    var owner: String
    var name: String

    var htmlURL: URL? { URL(string: "https://github.com/\(owner)/\(name)") }
    var apiURL: URL? { URL(string: "https://api.github.com/repos/\(owner)/\(name)") }
    /// The newest releases, newest first: the version history and the latest release in one request.
    var releasesURL: URL? {
        URL(string: "https://api.github.com/repos/\(owner)/\(name)/releases?per_page=\(GitHubClient.releasesPerPage)")
    }
    /// Every file of the default branch in one request.
    var treeURL: URL? { URL(string: "https://api.github.com/repos/\(owner)/\(name)/git/trees/HEAD?recursive=1") }
    /// A file of the default branch on GitHub's raw host, which doesn't count against the API limit.
    func rawFileURL(_ path: String) -> URL? {
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/HEAD/\(encoded)")
    }
    /// The README of the default branch, whatever its file name or folder.
    var readmeAPIURL: URL? { URL(string: "https://api.github.com/repos/\(owner)/\(name)/readme") }
    /// `README.md` of the default branch on the raw host.
    var rawReadmeURL: URL? { URL(string: "https://raw.githubusercontent.com/\(owner)/\(name)/HEAD/README.md") }
    /// Lower-cased `owner/name`, for cache keys.
    var key: String { "\(owner)/\(name)".lowercased() }
}

// In an extension, so the memberwise initializer stays.
extension GitHubRepository {
    private static let reservedOwners: Set<String> = [
        "orgs", "sponsors", "features", "apps", "marketplace", "settings", "topics", "about", "login", "site",
        "collections", "enterprise", "pricing", "users", "search", "explore", "trending", "readme", "security",
    ]

    /// The repository a github.com URL points into (homepage, release download, …).
    init?(url: URL) {
        guard let host = url.host()?.lowercased(), host == "github.com" || host == "www.github.com" else { return nil }
        let parts = url.path().split(separator: "/").map(String.init)
        guard parts.count >= 2, !Self.reservedOwners.contains(parts[0].lowercased()) else { return nil }
        var name = parts[1]
        if name.hasSuffix(".git") { name.removeLast(4) }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !name.isEmpty, name.unicodeScalars.allSatisfy(allowed.contains),
              parts[0].unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        owner = parts[0]
        self.name = name
    }
}

struct GitHubInfo: Sendable, Hashable {
    var repository: URL
    var stars: Int?
    var description: String?
    var releaseNotes: String?
    var releaseDate: Date?
    /// The release's tag as published, e.g. "v1.4.2".
    var releaseVersion: String?
    /// The published releases, newest first (the latest one included).
    var releases: [AppRelease] = []
}

/// A repository's README text, with the raw URL its relative links resolve against.
enum Readme: Sendable, Equatable {
    case found(text: String, base: URL)
    /// There is no README to read.
    case missing
    /// Rate limited or offline: try again later.
    case unavailable
}

/// Unauthenticated GitHub REST access (60 requests an hour per IP). At most two requests are in flight, so the rate
/// limit headers of one response are read before more go out. Once the quota is down to `reserve`, or GitHub reports
/// the limit, calls are skipped until the reset, leaving headroom for zerobrew's and Homebrew's release checks.
final class GitHubClient: Sendable {
    enum Outcome: Sendable {
        /// `complete` is false when the release lookup failed (rate limit / offline) and should be retried later.
        case found(GitHubInfo, complete: Bool)
        case missing
        /// Rate limited or offline: try again later.
        case unavailable
    }

    private enum Fetch<T> {
        case found(T)
        case missing
        case unavailable
    }

    private struct Repo: Decodable {
        var stargazersCount: Int?
        var description: String?
        var htmlURL: String?

        enum CodingKeys: String, CodingKey {
            case description
            case stargazersCount = "stargazers_count"
            case htmlURL = "html_url"
        }
    }

    struct Release: Decodable {
        var body: String?
        var publishedAt: String?
        var draft: Bool?
        var prerelease: Bool?
        var tagName: String?
        var name: String?
        var htmlURL: String?

        enum CodingKeys: String, CodingKey {
            case body, draft, prerelease, name
            case publishedAt = "published_at"
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    /// One file or folder of a repository tree.
    struct TreeEntry: Decodable, Sendable, Hashable {
        var path: String
        var type: String
        var size: Int?
    }

    private struct Tree: Decodable {
        var tree: [TreeEntry]
    }

    enum TreeOutcome: Sendable {
        case found([TreeEntry])
        case missing
        case unavailable
    }

    private struct ReadmeFile: Decodable {
        var content: String?
        var encoding: String?
        var downloadURL: String?

        enum CodingKeys: String, CodingKey {
            case content, encoding
            case downloadURL = "download_url"
        }
    }

    private let session: URLSession
    private let blockLimit = Mutex<Date>(.distantPast)
    private let limiter = AsyncLimiter(limit: 2)

    /// Requests left unused for others; enrichment stops when GitHub reports this many or fewer.
    static let reserve = 10
    /// Releases asked for at once: the version history shows these.
    static let releasesPerPage = 25
    /// Back-off after a 403 that isn't a rate limit (e.g. "Repository access blocked"); GitHub's suggested minimum.
    static let shortBackoff: TimeInterval = 60

    init(session: URLSession) {
        self.session = session
    }

    /// No request is made before this date.
    var blockedUntil: Date { blockLimit.withLock { $0 } }
    var isBlocked: Bool { blockedUntil > .now }

    func info(for repository: GitHubRepository) async -> Outcome {
        guard !isBlocked, let apiURL = repository.apiURL, let html = repository.htmlURL else { return .unavailable }
        let repo: Repo
        switch await get(Repo.self, from: apiURL) {
        case .found(let value): repo = value
        case .missing: return .missing
        case .unavailable: return .unavailable
        }
        var info = GitHubInfo(repository: URL(lenient: repo.htmlURL) ?? html, stars: repo.stargazersCount,
                              description: repo.description?.nonBlank)
        guard let releasesURL = repository.releasesURL else { return .found(info, complete: true) }
        switch await get([Lenient<Release>].self, from: releasesURL) {
        case .found(let list):
            Self.apply(list.compactMap(\.value), to: &info)
            return .found(info, complete: true)
        case .missing:
            return .found(info, complete: true)
        case .unavailable:
            return .found(info, complete: false)
        }
    }

    /// The version history (published releases, newest first) and the latest release's notes, date and tag. Drafts
    /// and pre-releases are left out, as GitHub's own "latest release" leaves them out.
    static func apply(_ releases: [Release], to info: inout GitHubInfo) {
        let published = releases.filter { $0.draft != true && $0.prerelease != true && $0.tagName?.nonBlank != nil }
        info.releases = published.map { release in
            let tag = release.tagName?.nonBlank ?? ""
            let name = release.name?.nonBlank.flatMap { $0 == tag || $0 == "v\(tag)" ? nil : $0 }
            return AppRelease(
                tag: tag,
                name: name,
                date: release.publishedAt.flatMap(ISODate.parse),
                notes: release.body.map(ReadmeDescription.releaseMarkdown)?.nonBlank.map { trimmedNotes($0) },
                url: URL(lenient: release.htmlURL).flatMap { $0.isSecureWebURL ? $0 : nil }
            )
        }
        if let latest = published.first {
            info.releaseNotes = latest.body.map(PlainText.releaseNotes)?.nonBlank.map { trimmedNotes($0) }
            info.releaseDate = latest.publishedAt.flatMap(ISODate.parse)
            info.releaseVersion = latest.tagName?.nonBlank
        }
    }

    /// Every file of the repository's default branch (`git/trees/HEAD?recursive=1`, one request). GitHub cuts very
    /// large trees short; what it sends is used.
    func tree(for repository: GitHubRepository) async -> TreeOutcome {
        guard !isBlocked, let url = repository.treeURL else { return .unavailable }
        switch await get(Tree.self, from: url) {
        case .found(let tree): return .found(tree.tree)
        case .missing: return .missing
        case .unavailable: return .unavailable
        }
    }

    /// The repository's README through the API (one request). Only used when `README.md` isn't on the raw host,
    /// e.g. for `readme.md`, `README.markdown` or `docs/README.md`. Text past `maxBytes` is cut off.
    func readme(for repository: GitHubRepository, maxBytes: Int) async -> Readme {
        guard !isBlocked, let url = repository.readmeAPIURL else { return .unavailable }
        switch await get(ReadmeFile.self, from: url) {
        case .found(let file):
            guard file.encoding == nil || file.encoding == "base64",
                  let content = file.content, let data = Data(base64Encoded: content, options: .ignoreUnknownCharacters),
                  let base = URL(lenient: file.downloadURL), base.isSecureWebURL else { return .missing }
            return .found(text: String(decoding: data.prefix(maxBytes), as: UTF8.self), base: base)
        case .missing: return .missing
        case .unavailable: return .unavailable
        }
    }

    private func get<T: Decodable>(_ type: T.Type, from url: URL) async -> Fetch<T> {
        var request = CatalogHTTPClient.request(url, timeout: 15, accept: "application/vnd.github+json")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let fetched = await limiter.run { () async -> (Data, URLResponse)? in
            // Checked again after waiting: the responses before this one may have used up the quota.
            guard !isBlocked else { return nil }
            return try? await session.data(for: request)
        }
        guard let (data, response) = fetched, let http = response as? HTTPURLResponse else { return .unavailable }
        let remaining = http.value(forHTTPHeaderField: "x-ratelimit-remaining").flatMap(Int.init)
        let lowOnQuota = remaining.map { $0 <= Self.reserve } ?? false
        if http.statusCode == 403 || http.statusCode == 429 {
            // GitHub sends x-ratelimit-reset on every response, so only a real rate limit blocks until the reset.
            if http.statusCode == 429 || lowOnQuota || http.value(forHTTPHeaderField: "retry-after") != nil {
                recordLimit(http)
            } else {
                block(until: .now.addingTimeInterval(Self.shortBackoff))
            }
            return .unavailable
        }
        if lowOnQuota { recordLimit(http) }
        if http.statusCode == 404 { return .missing }
        guard http.statusCode == 200, let value = try? JSONDecoder.brew.decode(T.self, from: data) else {
            return .unavailable
        }
        return .found(value)
    }

    private func recordLimit(_ response: HTTPURLResponse) {
        var until = Date.now.addingTimeInterval(15 * 60)
        // retry-after first: a secondary limit carries both headers and only asks for a short pause.
        if let retry = response.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init) {
            until = .now.addingTimeInterval(retry)
        } else if let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init) {
            until = Date(timeIntervalSince1970: reset)
        }
        block(until: min(until, .now.addingTimeInterval(2 * 3600)))
    }

    private func block(until date: Date) {
        blockLimit.withLock { $0 = max($0, date) }
    }

    /// Release notes can be huge (full changelogs); keep the first few thousand characters at a line break.
    private static func trimmedNotes(_ text: String) -> String {
        let limit = 4000
        guard text.count > limit else { return text }
        let prefix = text.prefix(limit)
        if let cut = prefix.lastIndex(of: "\n") { return String(prefix[..<cut]) + "\n…" }
        return String(prefix) + "…"
    }
}
