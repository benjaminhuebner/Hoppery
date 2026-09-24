//
//  DeclaredLeftovers.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.09.26.
//

import Foundation

/// Sorts the found items a package lists for removal into the app's own (checked from the start) and the unclear ones.
///
/// Homebrew vouches for its casks' `zap` paths. A folder that contains another declared path is a vendor folder
/// shared with other apps (Homebrew's `rmdir ~/Library/Application Support/Google` for Chrome), so it is never counted
/// as the app's own.
public struct DeclaredLeftovers: Sendable {
    /// Cask `zap` paths, `~` unexpanded.
    public let caskPaths: [String]

    public init(caskPaths: [String]) {
        self.caskPaths = caskPaths
    }

    public func classify(_ items: [LeftoverItem]) -> (owned: Set<LeftoverItem.ID>, unclear: Set<LeftoverItem.ID>) {
        let expanded = caskPaths.map(DeclaredPaths.expand)
        var owned: Set<LeftoverItem.ID> = []
        var unclear: Set<LeftoverItem.ID> = []
        for item in items where DeclaredPaths.matches(item.url, patterns: caskPaths) {
            let folder = (item.url.path as NSString).standardizingPath + "/"
            if expanded.contains(where: { $0.hasPrefix(folder) }) {
                unclear.insert(item.id)
            } else {
                owned.insert(item.id)
            }
        }
        return (owned, unclear)
    }
}

extension HopperyModel {
    /// The paths this app's package lists for removal (a cask's `zap`).
    public func declaredLeftovers(for app: CatalogApp) -> DeclaredLeftovers {
        DeclaredLeftovers(caskPaths: app.id.kind == .cask ? app.declaredLeftovers : [])
    }
}

/// Matches scanned leftover paths against declared paths (`~` and a glob in the last component allowed).
private enum DeclaredPaths {
    static func expand(_ pattern: String) -> String {
        (ShellEnvironment.expandingTilde(pattern) as NSString).standardizingPath
    }

    static func matches(_ url: URL, patterns: [String]) -> Bool {
        let path = (url.path as NSString).standardizingPath
        for pattern in patterns {
            let expanded = expand(pattern)
            if expanded == path { return true }
            if expanded.contains(where: { "*?[".contains($0) }), fnmatch(expanded, path, FNM_PATHNAME) == 0 {
                return true
            }
        }
        return false
    }
}
