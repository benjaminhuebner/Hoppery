//
//  HomebrewMapping.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.08.26.
//

import BrewCore
import Foundation

enum HomebrewMapping {
    /// A cask as an `InstalledPackage`, with the real app version from the bundle when the app is present.
    static func installedPackage(_ cask: HomebrewInfoResponse.Cask, home: URL,
                                 readApp: (URL) -> AppBundleInfo? = AppBundleReader.read) -> InstalledPackage {
        let app = appBundle(for: cask.artifacts, home: home, readApp: readApp)
        let caskroomVersion = cask.installed.map(VersionComparator.marketing)
        return InstalledPackage(
            appID: .cask(cask.canonicalToken),
            sourceID: .homebrew,
            token: cask.canonicalToken,
            kind: .cask,
            installedVersion: app?.version ?? caskroomVersion,
            appPath: app?.url,
            bundleIdentifier: app?.bundleIdentifier,
            installedAt: cask.installedTime.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            isDependency: false
        ).with(displayName: cask.displayName, retirement: cask.retirement)
    }

    static func installedPackage(_ formula: HomebrewInfoResponse.Formula) -> InstalledPackage? {
        guard let keg = formula.activeKeg else { return nil }
        return InstalledPackage(
            appID: .formula(formula.canonicalToken),
            sourceID: .homebrew,
            token: formula.canonicalToken,
            kind: .formula,
            installedVersion: keg.version,
            installedAt: keg.time.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            isDependency: !(keg.installedOnRequest ?? true)
        ).with(displayName: nil, retirement: formula.retirement)
    }

    static func appBundle(for artifacts: [CaskArtifact], home: URL,
                          readApp: (URL) -> AppBundleInfo?) -> AppBundleInfo? {
        for artifact in artifacts where artifact.isApp {
            for url in artifact.appLocations(home: home) {
                if let info = readApp(url) { return info }
            }
        }
        return nil
    }

    /// Outdated entries as `PendingUpdate`s.
    ///
    /// Casks whose real app updated itself to (or past) Homebrew's version are dropped: self-updating apps leave
    /// the Caskroom version behind. Casks with `auto_updates true` are always flagged `isSelfUpdating`, so
    /// automatic updates skip them even if Homebrew listed them without `--greedy-auto-updates`. Casks whose upgrade
    /// runs `sudo` (installer packages, uninstall steps as root) are flagged `needsAdministrator`.
    /// `casks` maps the short cask token to its installed info.
    static func pendingUpdates(
        _ response: HomebrewOutdatedResponse,
        casks: [String: InstalledCaskInfo]
    ) -> [PendingUpdate] {
        var updates: [PendingUpdate] = []
        for entry in response.casks where !entry.pinned {
            let info = casks[entry.name]
            let token = info?.token ?? entry.name
            let realVersion = info?.appVersion
            if let realVersion, entry.currentVersion != "latest" {
                // The Caskroom version is stale only if the real app moved away from what Homebrew installed.
                // If the app still matches it, trust Homebrew: a ",build" / "-build" / prerelease bump is a real update.
                let appMovedOn = entry.installedVersions.last.map {
                    VersionComparator.compare(VersionComparator.marketing($0),
                                              VersionComparator.marketing(realVersion)) != .orderedSame
                } ?? true
                if appMovedOn,
                   VersionComparator.compare(VersionComparator.marketing(realVersion),
                                             VersionComparator.marketing(entry.currentVersion)) != .orderedAscending {
                    continue
                }
            }
            updates.append(PendingUpdate(
                appID: .cask(token),
                sourceID: .homebrew,
                token: token,
                kind: .cask,
                installedVersion: realVersion ?? entry.installedVersions.last.map(VersionComparator.marketing),
                availableVersion: VersionComparator.marketing(entry.currentVersion),
                isSelfUpdating: info?.autoUpdates ?? false,
                needsAdministrator: info?.needsAdministrator ?? false
            ))
        }
        for entry in response.formulae where !entry.pinned {
            updates.append(PendingUpdate(
                appID: .formula(entry.name),
                sourceID: .homebrew,
                token: entry.name,
                kind: .formula,
                installedVersion: entry.installedVersions.last,
                availableVersion: entry.currentVersion
            ))
        }
        return updates
    }
}

/// What outdated-mapping needs to know about an installed cask.
struct InstalledCaskInfo: Sendable, Hashable {
    let token: String
    let appVersion: String?
    let autoUpdates: Bool
    /// Upgrading it runs `sudo` (`CaskArtifact.needsAdministrator`).
    var needsAdministrator = false
}

extension InstalledPackage {
    fileprivate func with(displayName: String?, retirement: String?) -> InstalledPackage {
        var package = self
        package.displayName = displayName
        package.retirement = retirement
        return package
    }
}
