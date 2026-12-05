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
        case .empty: String(localized: "An empty path was ignored.", bundle: #bundle)
        case .notAbsolute(let p): String(localized: "“\(p)” must start with “/” or “~/”.", bundle: #bundle)
        case .controlCharacters: String(localized: "A path containing control characters was ignored.", bundle: #bundle)
        case .traversal(let p): String(localized: "“\(p)” contains “..” or “.” components.", bundle: #bundle)
        case .doubleSlash(let p): String(localized: "“\(p)” contains “//”.", bundle: #bundle)
        case .globNotInLastComponent(let p): String(localized: "“\(p)” uses a wildcard outside its last component.",
                                                    bundle: #bundle)
        case .globTooBroad(let p):
            String(localized: "The wildcard in “\(p)” is too broad: only * and ? are allowed, with at least 4 literal characters in a row that name the app.", bundle: #bundle)
        case .tooManyMatches(let p, let count, let limit):
            String(localized: "“\(p)” matches \(count) items (the limit is \(limit)).", bundle: #bundle)
        case .isProtectedRoot(let p): String(localized: "“\(p)” is a system folder and can’t be removed.",
                                             bundle: #bundle)
        case .outsideAllowedLocations(let p): String(localized: "“\(p)” is outside the folders an app may clean up.",
                                                     bundle: #bundle)
        case .systemItem(let p): String(localized: "“\(p)” belongs to macOS and is never removed.", bundle: #bundle)
        }
    }
}

/// Validates `zap` paths and name-matched leftovers before removal: `/` or `~/` paths without control characters,
/// `.`, `..` or `//`, whose resolved parent lies strictly below an allowlisted root (the last component isn't
/// followed). Apple's own items are rejected, and below their folders an item must name the `owner`. Wildcards only
/// in the last component (`isSpecificPattern`), with at most `maximumGlobMatches` matches.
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

    /// Validates an existing absolute URL (e.g. a scanned leftover chosen in the UI). Wildcard characters in
    /// its name are taken literally.
    func validateExisting(_ url: URL, owner: UninstallOwnership? = nil) throws -> ResolvedPath {
        let path = url.path
        guard let match = try resolve(path, allowGlobs: false, owner: owner).first else {
            // Read only as "Skipped: …" in the output, like the reasons above.
            throw BrewError.unsupported(String(localized: "“\(path)” isn’t there anymore.", bundle: #bundle))
        }
        return match
    }

    private func resolve(_ declared: String, allowGlobs: Bool, owner: UninstallOwnership?) throws -> [ResolvedPath] {
        let (parent, last) = try split(declared, allowGlobs: allowGlobs)
        guard let realParent = FileProbe.realPath(parent) else { return [] }
        let allRoots = roots()

        // The final component is never resolved: a symlink there is removed as a link, so only the literal
        // path can name a root.
        if allRoots.contains(where: { $0.path == join(realParent, last) }) {
            throw UninstallPathError.isProtectedRoot(declared)
        }
        guard let root = allRoots.first(where: { realParent == $0.path || realParent.hasPrefix($0.path + "/") }) else {
            throw UninstallPathError.outsideAllowedLocations(declared)
        }
        let isPattern = allowGlobs && Self.isGlob(last)
        // In one of macOS's folders only the app's own files (its recent-documents list, its crash reports) qualify.
        let inSystemFolder = realParent.dropFirst(root.path.count).split(separator: "/")
            .contains { UninstallOwnership.isProtected(String($0)) }
        if inSystemFolder, owner == nil { throw UninstallPathError.systemItem(declared) }
        func isRemovable(_ name: String) -> Bool {
            !UninstallOwnership.isProtected(name) && (!inSystemFolder || owner?.ownsName(name) == true)
        }
        if !isPattern, !isRemovable(last) { throw UninstallPathError.systemItem(declared) }

        let names: [String]
        if isPattern {
            guard Self.isSpecificPattern(last), owner?.ownsPattern(last) ?? true else {
                throw UninstallPathError.globTooBroad(declared)
            }
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: realParent)) ?? []
            names = entries.filter { fnmatch(last, $0, FNM_PERIOD | FNM_NOESCAPE) == 0 && isRemovable($0) }.sorted()
            guard names.count <= Self.maximumGlobMatches else {
                throw UninstallPathError.tooManyMatches(declared, count: names.count, limit: Self.maximumGlobMatches)
            }
        } else {
            names = FileProbe.exists(join(realParent, last)) ? [last] : []
        }

        return names.map { name in
            ResolvedPath(url: URL(fileURLWithPath: join(realParent, name)), root: URL(fileURLWithPath: root.path, isDirectory: true),
                         requiresAdmin: root.requiresAdmin)
        }
    }

    // MARK: Parsing

    /// Splits into (parent path, last component). Throws for malformed input and for `/` itself.
    private func split(_ declared: String, allowGlobs: Bool) throws -> (String, String) {
        guard !declared.isEmpty else { throw UninstallPathError.empty }
        guard !declared.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw UninstallPathError.controlCharacters(declared)
        }
        guard declared.hasPrefix("/") || declared.hasPrefix("~/") else { throw UninstallPathError.notAbsolute(declared) }
        var expanded = ShellEnvironment.expandingTilde(declared, home: homeDirectory.path)
        if expanded.count > 1, expanded.hasSuffix("/") { expanded.removeLast() }
        guard !expanded.contains("//") else { throw UninstallPathError.doubleSlash(declared) }

        let components = expanded.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard !components.contains(where: { $0 == ".." || $0 == "." }) else { throw UninstallPathError.traversal(declared) }
        guard !allowGlobs || !components.dropLast().contains(where: Self.isGlob) else {
            throw UninstallPathError.globNotInLastComponent(declared)
        }
        guard let last = components.last, !last.isEmpty else { throw UninstallPathError.outsideAllowedLocations(declared) }
        let parent = "/" + components.dropLast().joined(separator: "/")
        return (parent, last)
    }

    static func isGlob(_ component: String) -> Bool {
        component.contains { $0 == "*" || $0 == "?" || $0 == "[" }
    }

    /// Only `*` and `?` (no bracket expressions or escapes) and at least 4 literal characters in a row.
    /// A trailing extension doesn't count, so `*.plist` or `*.savedState` can't match a whole folder.
    static func isSpecificPattern(_ pattern: String) -> Bool {
        guard !pattern.contains(where: { $0 == "[" || $0 == "]" || $0 == "\\" }) else { return false }
        let stem = pattern.replacing(/\.[A-Za-z0-9]+$/, with: "")
        return stem.split(whereSeparator: { $0 == "*" || $0 == "?" }).contains { $0.count >= 4 }
    }

    private func join(_ parent: String, _ name: String) -> String {
        parent == "/" ? "/" + name : parent + "/" + name
    }
}
