//
//  CatalogMerger.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.08.26.
//

import BrewCore
import Foundation

/// Everything the merge needs, already normalized.
struct CatalogSources: Sendable {
    var casks: PackageIndex
    /// Nil when command line tools are off (formula.json isn't fetched) or unavailable.
    var formulae: PackageIndex?
    var analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]]
    var curated: CuratedCatalog
    var caskFlow: CaskFlowData
    var addedDates: [String: Date]

    init(casks: PackageIndex, formulae: PackageIndex? = nil,
         analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [:], curated: CuratedCatalog = .empty,
         caskFlow: CaskFlowData = .empty, addedDates: [String: Date] = [:]) {
        self.casks = casks; self.formulae = formulae; self.analytics = analytics; self.curated = curated
        self.caskFlow = caskFlow; self.addedDates = addedDates
    }
}

/// Builds the de-duplicated `CatalogSnapshot` (rules documented on `CatalogService.loadSnapshot`).
struct CatalogMerger {
    let input: CatalogBuildInput
    let sources: CatalogSources
    /// Tokens known to have a CaskFlow icon: the curated list plus CaskFlow's live list (the curated list is a
    /// build-time copy of CaskFlow's, so it misses newer casks); nil = assume all casks do.
    private let iconTokens: Set<String>?

    init(input: CatalogBuildInput, sources: CatalogSources) {
        self.input = input
        self.sources = sources
        // An empty curated list means "unknown", not "no icons".
        let curated = sources.curated.iconTokens.flatMap { $0.isEmpty ? nil : Set($0) }
        if let curated, let live = sources.caskFlow.iconTokens {
            iconTokens = curated.union(live)
        } else {
            iconTokens = curated ?? sources.caskFlow.iconTokens
        }
    }

    // MARK: Offers

    private func capabilities(_ kind: SourceKind) -> Set<PackageKind> {
        if let explicit = input.managerCapabilities[kind] { return explicit }
        switch kind {
        case .homebrew: return [.cask, .formula]
        // Casks only when they are nothing but command line binaries (`HomebrewPackage.isZerobrewInstallable`).
        case .zerobrew: return [.formula, .cask]
        }
    }

    private func offer(from source: PackageSource, token: String, kind: PackageKind, version: String?) -> SourceOffer {
        SourceOffer(sourceID: source.id, sourceKind: source.kind, sourceName: source.name, token: token, kind: kind, version: version)
    }

    // MARK: Apps

    /// Builds the entry for a Homebrew package. Its bundle id comes from a reliable source (curated catalog,
    /// CaskFlow's bundle scan or `uninstall.quit`) when there is one, else from the cask's other artifacts.
    private func makeApp(_ package: HomebrewPackage, offers: [SourceOffer], installs30: Int?) -> CatalogApp {
        let id = package.id
        let curated = sources.curated.apps[id.rawValue]
        let isCask = package.kind == .cask

        let reliableBundleID: String? = curated?.bundleIdentifier?.nonBlank
            ?? sources.curated.bundleIdentifiers[id.rawValue]?.nonBlank
            ?? (isCask ? sources.caskFlow.bundleIdentifier(for: package.token, appArtifacts: package.appArtifacts) : nil)
            ?? package.quitBundleIdentifiers.first
        let bundleID = reliableBundleID ?? package.bundleIdentifiers.first

        let name = curated?.name?.nonBlank
            ?? Self.variantName(isCask ? (package.names.first ?? package.token) : package.token, token: package.token)
        let subtitle = curated?.subtitle?.nonBlank ?? Self.cleanedSubtitle(package.desc)
        let developer = curated?.developer?.nonBlank
        let tags = curated?.tags ?? []
        let extraNames = package.names.dropFirst().joined(separator: " ")

        return CatalogApp(
            id: id,
            kind: package.kind,
            name: name,
            subtitle: subtitle,
            summary: package.desc,
            longDescription: curated?.description?.nonBlank,
            developer: developer,
            homepage: package.homepage,
            version: package.version,
            iconURL: curated?.iconURL ?? (isCask && hasCaskFlowIcon(package.token) ? HopperyAPI.caskFlowIconURL(token: package.token) : nil),
            screenshots: curated?.screenshots ?? [],
            categories: categories(for: package, curated: curated),
            bundleIdentifier: bundleID,
            minimumSystemVersion: package.minimumMacOS,
            autoUpdates: package.autoUpdates,
            isDeprecated: package.isDeprecated,
            isOpenSource: curated?.isOpenSource ?? (package.kind == .formula ? true : nil),
            license: package.license,
            caveats: package.caveats,
            editorsNote: curated?.editorsNote?.nonBlank,
            installs30d: installs30,
            appArtifacts: package.appArtifacts,
            dependencies: package.dependencies,
            hasDeepUninstall: package.hasZap,
            isCommandLine: package.isCommandLine,
            addedDate: isCask ? sources.addedDates[package.token] : nil,
            declaredLeftovers: package.zapPaths,
            offers: offers,
            searchText: Self.searchText(name: name, token: id.token, subtitle: subtitle, summary: package.desc,
                                        tags: tags, developer: developer, extra: extraNames)
        )
    }

    /// Homebrew `desc` as a subtitle: first letter capitalized (unless it's a word like "macOS"), no trailing period.
    static func cleanedSubtitle(_ desc: String?) -> String? {
        guard var text = desc?.nonBlank else { return nil }
        if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
        let firstWord = text.prefix { !$0.isWhitespace }
        if let first = firstWord.first, first.isLowercase, !firstWord.contains(where: \.isUppercase) {
            text = first.uppercased() + text.dropFirst()
        }
        return text.nonBlank
    }

    /// `CatalogApp.makeSearchText` plus the cask's further names (`extra`).
    static func searchText(name: String, token: String, subtitle: String?, summary: String?, tags: [String],
                           developer: String?, extra: String) -> String {
        let base = CatalogApp.makeSearchText(name: name, token: token, subtitle: subtitle, summary: summary,
                                             tags: tags, developer: developer)
        guard !extra.isEmpty else { return base }
        return base + " " + extra.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: Indexes

    private func categoryIndex(_ apps: [AppID: CatalogApp]) -> [AppCategory: [AppID]] {
        // Sort once by popularity (ties: name), then bucket; buckets keep that order.
        let ordered = apps.values
            .map { (installs: $0.installs30d ?? 0, name: $0.name.lowercased(), app: $0) }
            .sorted { $0.installs != $1.installs ? $0.installs > $1.installs : $0.name < $1.name }
        var index: [AppCategory: [AppID]] = [:]
        for entry in ordered {
            for category in Self.distinct(entry.app.categories) { index[category, default: []].append(entry.app.id) }
        }
        return index
    }

    private func table(_ endpoint: AnalyticsEndpoint, _ period: ChartPeriod) -> AnalyticsTable {
        sources.analytics[endpoint]?[period] ?? .empty
    }

    /// Charts of Homebrew's own packages: Homebrew's analytics also count third-party tap packages (by full name),
    /// which the charts leave out even when a tap on this Mac offers them.
    private func analytics(apps: [AppID: CatalogApp]) -> [ChartKind: [ChartPeriod: [AnalyticsEntry]]] {
        var result: [ChartKind: [ChartPeriod: [AnalyticsEntry]]] = [:]
        let apps = input.tapCatalog.taps.isEmpty ? apps : apps.filter { $0.key.tap == nil }
        for period in ChartPeriod.allCases {
            let casks = table(.caskInstall, period).rows.filter { apps[.cask($0.token)] != nil }
            let topCasks = casks
                .filter { apps[.cask($0.token)]?.isCommandLine == false }
                .map { AnalyticsEntry(id: .cask($0.token), rank: $0.rank, count: $0.count) }
            if !topCasks.isEmpty { result[.topCasks, default: [:]][period] = topCasks }

            // Command line tools: formulae installed on request, plus binary-only casks (e.g. `codex`).
            let formulae = table(.installOnRequest, period).rows
                .filter { apps[.formula($0.token)] != nil }
                .map { (id: AppID.formula($0.token), row: $0) }
            if !formulae.isEmpty {
                let cliCasks = casks.filter { apps[.cask($0.token)]?.isCommandLine == true }.map { (id: AppID.cask($0.token), row: $0) }
                let merged = (formulae + cliCasks).sorted { $0.row.count > $1.row.count }
                result[.topFormulae, default: [:]][period] = merged.enumerated().map { index, item in
                    AnalyticsEntry(id: item.id, rank: index + 1, count: item.row.count)
                }
            }
        }
        let trending = HomebrewAnalytics.trending(recent: table(.caskInstall, .days30), year: table(.caskInstall, .days365)) { token in
            guard let app = apps[.cask(token)] else { return false }
            return !app.isCommandLine && !app.isDeprecated
        }
        if !trending.isEmpty { result[.trending] = [.days30: trending] }
        return result
    }

    // MARK: Editorial

    private func resolve(_ ids: [AppID], apps: [AppID: CatalogApp], aliases: [AppID: AppID]) -> [AppID] {
        var seen = Set<AppID>()
        return ids.compactMap { id in
            let canonical = apps[id] != nil ? id : aliases[id]
            guard let canonical, apps[canonical] != nil, seen.insert(canonical).inserted else { return nil }
            return canonical
        }
    }

    private func stories(apps: [AppID: CatalogApp], aliases: [AppID: AppID]) -> [FeaturedStory] {
        sources.curated.stories.compactMap { story in
            var story = story
            story.appIDs = resolve(story.appIDs, apps: apps, aliases: aliases)
            return story.appIDs.isEmpty ? nil : story
        }
    }

    private func collections(apps: [AppID: CatalogApp], aliases: [AppID: AppID]) -> [EditorialCollection] {
        sources.curated.collections.compactMap { collection in
            var collection = collection
            collection.appIDs = resolve(collection.appIDs, apps: apps, aliases: aliases)
            return collection.appIDs.isEmpty ? nil : collection
        }
    }
}
