//
//  CatalogMerger+Taps.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 04.11.26.
//

import BrewCore
import Foundation

extension CatalogMerger {
    /// The packages of third-party taps (`CatalogBuildInput.tapCatalog`), by their full names (`cask:user/tap/token`),
    /// so a tap's `firefox` is never Homebrew's own.
    ///
    /// - Only Homebrew offers them, as "Homebrew (user/tap)": zerobrew installs from homebrew/core only.
    /// - They have no category, analytics, curated text or catalog icon (those are keyed by Homebrew's own tokens),
    ///   so only search and Installed show them; `IconFinder` looks for an icon on their own pages.
    /// - Packages Homebrew doesn't describe (an untrusted tap, or `brew info` failed) are listed by name only.
    /// - Formulae only with command line tools on, like Homebrew's own.
    ///
    /// - Returns: the apps, and the download address of each described package. Like Homebrew's own, it is how the
    ///   product page finds the GitHub repository of an app whose homepage is elsewhere.
    func tapApps() -> (apps: [AppID: CatalogApp], downloadURLs: [AppID: URL]) {
        let catalog = input.tapCatalog
        guard !catalog.taps.isEmpty else { return ([:], [:]) }
        let homebrew = input.sources.first { $0.kind == .homebrew && $0.isEnabled }
        let installable = input.managerCapabilities[.homebrew] ?? [.cask, .formula]

        var apps: [AppID: CatalogApp] = [:]
        var downloadURLs: [AppID: URL] = [:]
        for tap in catalog.taps where !TapName.isCoreOrCask(tap.name) {
            var described: [String: TapPackages.Entry] = [:]
            for kind in [PackageKind.cask, .formula] {
                guard let data = catalog.details[TapCatalog.detailsKey(tap: tap.name, kind: kind)] else { continue }
                described.merge(TapPackages.decode(data)) { first, _ in first }
            }
            let sourceName = "\(homebrew?.name ?? SourceKind.homebrew.displayName) (\(tap.name))"
            func offers(_ token: String, _ kind: PackageKind, _ version: String?) -> [SourceOffer] {
                guard let homebrew, installable.contains(kind) else { return [] }
                return [SourceOffer(sourceID: homebrew.id, sourceKind: .homebrew, sourceName: sourceName, token: token,
                                    kind: kind, version: version)]
            }

            var tokens = tap.caskTokens.map { ($0, PackageKind.cask) }
            if input.includeCommandLineTools { tokens += tap.formulaNames.map { ($0, PackageKind.formula) } }
            for (token, kind) in tokens where TapName.ofPackage(token) == tap.name {
                let id = AppID(kind: kind, token: token)
                if let entry = described[token.lowercased()] {
                    guard !entry.isHidden else { continue }
                    apps[id] = Self.tapApp(entry, id: id, kind: kind,
                                           offers: offers(entry.fullName, kind, entry.package.version))
                    downloadURLs[id] = entry.package.downloadURL
                } else {
                    apps[id] = CatalogApp(id: id, kind: kind, name: TapName.shortName(token),
                                          isCommandLine: kind == .formula, offers: offers(token, kind, nil))
                }
            }
            Self.distinguishSameNames(in: &apps, tap: tap.name)
        }
        return (apps, downloadURLs)
    }

    /// A tap package Homebrew described. Its metadata is only Homebrew's: the curated catalog and CaskFlow are keyed
    /// by Homebrew's own tokens, and a tap package of the same short name is a different one.
    private static func tapApp(_ entry: TapPackages.Entry, id: AppID, kind: PackageKind,
                               offers: [SourceOffer]) -> CatalogApp {
        let package = entry.package
        let name = kind == .cask ? (package.names.first ?? package.token) : package.token
        let subtitle = cleanedSubtitle(package.desc)
        let extraNames = package.names.dropFirst().joined(separator: " ")
        let repository = package.homepage.flatMap(GitHubRepository.init(url:))
            ?? package.downloadURL.flatMap(GitHubRepository.init(url:))
        return CatalogApp(
            id: id,
            kind: kind,
            name: name,
            subtitle: subtitle,
            summary: package.desc,
            homepage: package.homepage,
            version: package.version,
            bundleIdentifier: package.quitBundleIdentifiers.first ?? package.bundleIdentifiers.first,
            minimumSystemVersion: package.minimumMacOS,
            autoUpdates: package.autoUpdates,
            isDeprecated: package.isDeprecated,
            license: package.license,
            caveats: package.caveats,
            appArtifacts: package.appArtifacts,
            dependencies: package.dependencies,
            hasDeepUninstall: package.hasZap,
            isCommandLine: package.isCommandLine,
            declaredLeftovers: package.zapPaths,
            offers: offers,
            searchText: searchText(name: name, token: id.token, subtitle: subtitle, summary: package.desc, tags: [],
                                   developer: nil, extra: extraNames),
            repository: repository?.htmlURL
        )
    }

    /// Tells apart a tap's packages of the same name (`aerospace`, `aerospace@0.15.2`, `aerospace-dev`, all
    /// "AeroSpace"): the shortest token keeps the name, the others get a suffix ("AeroSpace 0.15.2",
    /// "AeroSpace (dev)").
    static func distinguishSameNames(in apps: inout [AppID: CatalogApp], tap: String) {
        let inTap = apps.values.filter { $0.id.tap == tap }
        for group in Dictionary(grouping: inTap, by: { "\($0.kind.rawValue):\($0.name.lowercased())" }).values
        where group.count > 1 {
            let byLength = group.sorted {
                let a = TapName.shortName($0.id.token), b = TapName.shortName($1.id.token)
                return a.count != b.count ? a.count < b.count : a < b
            }
            let primary = TapName.shortName(byLength[0].id.token)
            for app in byLength.dropFirst() {
                let short = TapName.shortName(app.id.token)
                let suffix: String
                if let at = short.firstIndex(of: "@") {
                    suffix = String(short[short.index(after: at)...])
                } else if short.hasPrefix(primary + "-") {
                    suffix = "(\(short.dropFirst(primary.count + 1)))"
                } else {
                    suffix = "(\(short))"
                }
                guard !suffix.isEmpty else { continue }
                var renamed = app
                renamed.name = "\(app.name) \(suffix)"
                apps[app.id] = renamed
            }
        }
    }
}
