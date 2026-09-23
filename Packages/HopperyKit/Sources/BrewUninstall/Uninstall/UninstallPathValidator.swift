//
//  UninstallPathValidator.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.09.26.
//

import BrewCore
import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Why a declared uninstall path was rejected.
enum UninstallPathError: Error, LocalizedError, Sendable, Equatable {
    case empty
    case notAbsolute(String)
    case controlCharacters(String)
    case traversal(String)
    case doubleSlash(String)
    case globNotInLastComponent(String)
    case globTooBroad(String)
    case tooManyMatches(String, count: Int, limit: Int)
    case isProtectedRoot(String)
    case outsideAllowedLocations(String)
    case systemItem(String)

    var errorDescription: String? {
        switch self {
        case .empty: "An empty path was ignored."
        case .notAbsolute(let p): "“\(p)” must start with “/” or “~/”."
        case .controlCharacters: "A path containing control characters was ignored."
        case .traversal(let p): "“\(p)” contains “..” or “.” components."
        case .doubleSlash(let p): "“\(p)” contains “//”."
        case .globNotInLastComponent(let p): "“\(p)” uses a wildcard outside its last component."
        case .globTooBroad(let p):
            "The wildcard in “\(p)” is too broad: only * and ? are allowed, with at least 4 literal characters in a row that name the app."
        case .tooManyMatches(let p, let count, let limit): "“\(p)” matches \(count) items (the limit is \(limit))."
        case .isProtectedRoot(let p): "“\(p)” is a system folder and can’t be removed."
        case .outsideAllowedLocations(let p): "“\(p)” is outside the folders an app may clean up."
        case .systemItem(let p): "“\(p)” belongs to macOS and is never removed."
        }
    }
}

/// Validates the paths a cask lists for removal (`zap`) and the leftovers found by name before anything is removed.
///
/// Rules:
/// - Paths start with `/` or `~/`; no control characters, no `..`/`.` components, no `//`.
/// - The parent's symlinks are resolved (`realpath`) and the result must lie strictly below an allowlisted
///   root; a root itself is never a target. The last component is never followed, so a symlink there is
///   removed as a link.
/// - An item that is Apple's or macOS's own (`UninstallOwnership.isProtected`) is rejected, and a wildcard skips such
///   matches. Below such a folder, an item has to name the `owner`.
/// - Wildcards (`*`, `?`) only in the last component, with at least 4 literal characters in a row (a trailing
///   extension such as `.plist` doesn't count), and at most `maximumGlobMatches` matches. Bracket expressions and
///   escapes are rejected.
struct UninstallPathValidator: Sendable {
    struct ResolvedPath: Sendable, Hashable {
        /// The item to remove (parent resolved, last component as found on disk).
        var url: URL
        /// The allowlisted root it lies under.
        var root: URL
        /// Under `/Library`: needs administrator rights.
        var requiresAdmin: Bool
    }

    static let maximumGlobMatches = 50

    let homeDirectory: URL
    let systemLibrary: URL
    /// Home-relative paths accepted as additional (user) roots.
    let additionalHomeRoots: [String]

    init(
        homeDirectory: URL = ShellEnvironment.homeDirectory,
        systemLibrary: URL = URL(fileURLWithPath: "/Library", isDirectory: true),
        additionalHomeRoots: [String] = []
    ) {
        self.homeDirectory = homeDirectory
        self.systemLibrary = systemLibrary
        self.additionalHomeRoots = additionalHomeRoots
    }

    struct Root: Hashable {
        var path: String
        var requiresAdmin: Bool
    }

    /// Allowlisted roots that exist, with symlinks resolved.
    func roots() -> [Root] {
        let home = homeDirectory.path
        let system = systemLibrary.path
        var candidates: [(String, Bool)] = UninstallLocations.userLibraryFolders.map { ("\(home)/Library/\($0)", false) }
        candidates += additionalHomeRoots.map { ("\(home)/\($0)", false) }
        candidates += UninstallLocations.systemLibraryFolders.map { ("\(system)/\($0)", true) }
        var seen = Set<String>()
        return candidates.compactMap { path, admin in
            guard let real = FileProbe.realPath(path), seen.insert(real).inserted else { return nil }
            return Root(path: real, requiresAdmin: admin)
        }
    }

    /// Validates a declared path and returns the matching items that exist (possibly none). With an `owner`, a
    /// wildcard must also name the app: one of its literal runs has to contain one of `owner`'s tokens, so a pattern
    /// can't sweep up other apps' files.
    func resolve(_ declared: String, owner: UninstallOwnership? = nil) throws -> [ResolvedPath] {
        try resolve(declared, allowGlobs: true, owner: owner)
    }
}
