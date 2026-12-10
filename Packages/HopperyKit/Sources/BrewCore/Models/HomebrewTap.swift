//
//  HomebrewTap.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// A third-party Homebrew tap: a git repository of formulae and casks that anyone can publish and nobody reviews
/// (https://docs.brew.sh/Taps). Its packages show up in search, Installed and the tap's own page, never in Discover,
/// Charts or categories. Homebrew refuses to load a tap's packages until it is trusted (`brew trust`).
public struct HomebrewTap: Hashable, Codable, Sendable, Identifiable {
    /// `user/repository` as Homebrew names it, lower-cased: "openai/tools".
    public var name: String
    /// The git remote it was cloned from, e.g. "https://github.com/openai/homebrew-tools".
    public var remote: String?
    /// One of Homebrew's own taps (`homebrew/…`), which Homebrew always trusts.
    public var isOfficial: Bool
    /// Homebrew loads all its packages: an official tap, a trusted one, or a Homebrew from before tap trust.
    /// Otherwise only the packages in `trustedPackages` load.
    public var isTrusted: Bool
    /// Full names, e.g. "openai/tools/tart".
    public var formulaNames: [String]
    /// Full tokens, e.g. "openai/tools/openai".
    public var caskTokens: [String]
    /// Full names of packages trusted one by one although the tap isn't: `brew trust --cask …`, or installed by
    /// their full name, which trusts them.
    public var trustedPackages: [String]
    /// When the tap's git HEAD last moved. Read from the file system, never with git, which needs Apple's command
    /// line tools.
    public var lastChange: Date?

    public var id: String { name }

    public init(name: String, remote: String? = nil, isOfficial: Bool = false, isTrusted: Bool,
                formulaNames: [String] = [], caskTokens: [String] = [], trustedPackages: [String] = [],
                lastChange: Date? = nil) {
        self.name = name; self.remote = remote; self.isOfficial = isOfficial; self.isTrusted = isTrusted
        self.formulaNames = formulaNames; self.caskTokens = caskTokens; self.trustedPackages = trustedPackages
        self.lastChange = lastChange
    }

    /// The casks the store lists: all but Hoppery's own, which it never offers (`CatalogApp.isHoppery`).
    public var listedCaskTokens: [String] {
        caskTokens.filter { AppID.cask($0) != .hopperyCask }
    }

    /// Whether Homebrew loads this package of the tap (its full name).
    public func trusts(_ token: String) -> Bool {
        isTrusted || trustedPackages.contains(token.lowercased())
    }

    /// The tap's web page. https only: an ssh: or file: remote must not open another app.
    public var webURL: URL? {
        guard let remote, let url = URL(string: remote.hasSuffix(".git") ? String(remote.dropLast(4)) : remote),
              url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }
}

/// The names Homebrew gives taps and their packages (`tap_constants.rb`).
public enum TapName {
    /// Characters of a tap's user and repository (`HOMEBREW_TAP_NAME_REGEX`, `[\w.-]+/[\w.-]+`).
    private static let componentCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
    /// Characters of a formula name or cask token (`HOMEBREW_PACKAGE_NAME_REGEX`, `[\w+\-.@]+`).
    private static let packageCharacters = componentCharacters.union(CharacterSet(charactersIn: "+@"))

    /// Whether `name` is a valid `user/repository`. Neither part may start with "-" (it would read as an option) or
    /// be "." or "..".
    public static func isValid(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { isComponent($0, characters: componentCharacters) }
    }

    /// The tap of a package's full name: "openai/tools" for "openai/tools/tart". Nil unless `token` has exactly
    /// the form `user/repository/name` with valid parts.
    public static func ofPackage(_ token: String) -> String? {
        let parts = token.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, isComponent(parts[0], characters: componentCharacters),
              isComponent(parts[1], characters: componentCharacters),
              isComponent(parts[2], characters: packageCharacters) else { return nil }
        return "\(parts[0])/\(parts[1])".lowercased()
    }

    /// "tart" for "openai/tools/tart"; the token itself when it has no tap.
    public static func shortName(_ token: String) -> String {
        guard ofPackage(token) != nil, let slash = token.lastIndex(of: "/") else { return token }
        return String(token[token.index(after: slash)...])
    }

    /// One of Homebrew's own taps (`homebrew/…`).
    public static func isOfficial(_ tap: String) -> Bool {
        tap.lowercased().hasPrefix("homebrew/")
    }

    /// homebrew/core and homebrew/cask: what Homebrew's JSON API already covers.
    public static func isCoreOrCask(_ tap: String) -> Bool {
        ["homebrew/core", "homebrew/cask"].contains(tap.lowercased())
    }

    private static func isComponent(_ part: Substring, characters: CharacterSet) -> Bool {
        !part.isEmpty && part.count <= 128 && part != "." && part != ".." && !part.hasPrefix("-")
            && part.unicodeScalars.allSatisfy(characters.contains)
    }
}

extension AppID {
    /// The third-party tap of a package: "openai/tools" for `cask:openai/tools/openai`. Tap packages are named by
    /// their full token, so a tap's `firefox` can't be mistaken for `cask:firefox`. Nil for Homebrew's own packages.
    public var tap: String? {
        TapName.ofPackage(token)
    }
}

/// What the user enters to add a tap: `user/repository`, or a git address Homebrew can clone
/// (`brew tap <user>/<repository> <URL>`), whose name is taken from its path.
public struct TapReference: Hashable, Sendable {
    /// `user/repository`, lower-cased, without the "homebrew-" prefix of the repository (as `Tap.fetch` names it).
    public let name: String
    /// The git address, when one was given.
    public let remote: String?

    public init(name: String, remote: String? = nil) {
        self.name = name; self.remote = remote
    }

    /// Hosts whose repository addresses are `https://host/user/repository`.
    private static let gitHosts: Set<String> = ["github.com", "gitlab.com", "codeberg.org", "bitbucket.org"]

    /// The tap `text` names, or nil: `user/repository` (a user name has no dots, so "example.com/apps" isn't one), a
    /// GitHub, GitLab, Codeberg or Bitbucket URL, or any `https://`, `ssh://` or `git@` address ending in ".git".
    public static func parse(_ text: String) -> TapReference? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }

        if !trimmed.contains(":") {
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].contains("."),
                  !parts[1].lowercased().hasSuffix(".json") else { return nil }
            return named(user: parts[0], repository: parts[1], remote: nil)
        }

        // scp-like `git@github.com:user/homebrew-repository.git`.
        if !trimmed.contains("://"), let colon = trimmed.firstIndex(of: ":"), trimmed[..<colon].contains("@") {
            let path = trimmed[trimmed.index(after: colon)...]
            return fromPath(path, remote: trimmed, requiresGitSuffix: false)
        }

        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              ["https", "ssh"].contains(scheme), let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        let isKnownHost = gitHosts.contains(host) || gitHosts.contains(where: { host == "www.\($0)" })
        return fromPath(Substring(url.path(percentEncoded: false)), remote: trimmed,
                        requiresGitSuffix: !isKnownHost, exactlyTwoComponents: isKnownHost)
    }

    private static func fromPath(_ path: Substring, remote: String, requiresGitSuffix: Bool,
                                 exactlyTwoComponents: Bool = false) -> TapReference? {
        var path = String(path)
        while path.hasSuffix("/") { path.removeLast() }
        let hasGitSuffix = path.lowercased().hasSuffix(".git")
        if hasGitSuffix { path.removeLast(4) }
        guard hasGitSuffix || !requiresGitSuffix else { return nil }
        let parts = path.split(separator: "/")
        guard parts.count >= 2, !exactlyTwoComponents || parts.count == 2 else { return nil }
        return named(user: parts[parts.count - 2], repository: parts[parts.count - 1], remote: remote)
    }

    private static func named(user: Substring, repository: Substring, remote: String?) -> TapReference? {
        var repository = repository.lowercased()
        for prefix in ["homebrew-", "linuxbrew-"] where repository.hasPrefix(prefix) {
            repository.removeFirst(prefix.count)
        }
        let name = "\(user.lowercased())/\(repository)"
        guard TapName.isValid(name) else { return nil }
        return TapReference(name: name, remote: remote)
    }

    /// Hoppery's own tap, added and trusted once per Mac (`HopperyModel.addHopperyTapIfNeeded`); after that it is
    /// a source like any other and can be removed.
    public static let hoppery = TapReference(name: "benjaminhuebner/tap")

    /// Where Homebrew clones it from: the address given, else GitHub's (`Tap#default_remote`).
    public var displayRemote: String {
        if let remote { return remote }
        let parts = name.split(separator: "/")
        guard parts.count == 2 else { return name }
        return "https://github.com/\(parts[0])/homebrew-\(parts[1])"
    }
}

extension AppID {
    /// Hoppery's cask in its own tap (`TapReference.hoppery`).
    public static let hopperyCask = AppID.cask("\(TapReference.hoppery.name)/hoppery")
}

/// What the third-party taps on this Mac offer (`PackageBackend.tapCatalog(previous:)`), as the catalog merges it.
public struct TapCatalog: Hashable, Codable, Sendable {
    /// Installed taps besides homebrew/core and homebrew/cask, sorted by name.
    public var taps: [HomebrewTap]
    /// What `brew info --json=v2` printed for the packages Homebrew trusts, one document per tap and kind
    /// (`detailsKey(tap:kind:)`). It is the JSON of Homebrew's API (`Cask#to_h`, `Formula#to_hash`), so the catalog
    /// reads it with the same decoder. Packages without details are listed by name only.
    public var details: [String: Data]
    /// When the taps were last read; nil before the first time.
    public var refreshedAt: Date?

    public init(taps: [HomebrewTap] = [], details: [String: Data] = [:], refreshedAt: Date? = nil) {
        self.taps = taps; self.details = details; self.refreshedAt = refreshedAt
    }

    public static let empty = TapCatalog()

    public func tap(named name: String) -> HomebrewTap? {
        taps.first { $0.name == name.lowercased() }
    }

    public static func detailsKey(tap: String, kind: PackageKind) -> String {
        "\(tap.lowercased())|\(kind.rawValue)"
    }

    /// Same taps and details, whenever they were read.
    public func hasSameContent(as other: TapCatalog) -> Bool {
        taps == other.taps && details == other.details
    }
}

/// An untrusted tap the user is asked about (`HopperyModel.trustRequest`).
public struct TapTrustRequest: Hashable, Sendable, Identifiable {
    /// `user/repository`.
    public let tap: String
    /// The app being installed or updated when Homebrew refused.
    public let appID: AppID?
    public let appName: String?

    public var id: String { tap }

    public init(tap: String, appID: AppID? = nil, appName: String? = nil) {
        self.tap = tap; self.appID = appID; self.appName = appName
    }
}

/// The failure message for an untrusted tap, and its inverse. The model turns such a failure into a question
/// (`HopperyModel.askAboutUntrustedTaps()`), so the message is built and read in one place.
public enum TapTrust {
    public static func refusal(tap: String) -> String {
        String(
            localized: "Couldn’t use the developer’s source \(tap) because it isn’t trusted yet. Choose Try Again to trust it.",
            bundle: #bundle, comment: "%@ is a source’s name (user/repository); Try Again is a button.")
    }

    /// The tap a `refusal(tap:)` message names, or nil for any other message.
    public static func tap(inRefusal message: String) -> String? {
        // The localized text before and after the name.
        let parts = refusal(tap: marker).components(separatedBy: marker)
        guard parts.count == 2, message.count > parts[0].count + parts[1].count,
              message.hasPrefix(parts[0]), message.hasSuffix(parts[1]) else { return nil }
        let tap = String(message.dropFirst(parts[0].count).dropLast(parts[1].count))
        return TapName.isValid(tap) ? tap : nil
    }

    private static let marker = "\u{FFFC}"
}
