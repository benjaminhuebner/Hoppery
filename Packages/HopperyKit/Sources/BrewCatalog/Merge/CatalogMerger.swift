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
    /// When packages got their newest version (the Hoppery API's `updated.json`); nil when it couldn't be loaded.
    var updated: APIUpdated?

    init(casks: PackageIndex, formulae: PackageIndex? = nil,
         analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [:], curated: CuratedCatalog = .empty,
         caskFlow: CaskFlowData = .empty, addedDates: [String: Date] = [:], updated: APIUpdated? = nil) {
        self.casks = casks; self.formulae = formulae; self.analytics = analytics; self.curated = curated
        self.caskFlow = caskFlow; self.addedDates = addedDates; self.updated = updated
    }
}

struct MergeResult: Sendable {
    var snapshot: CatalogSnapshot
    /// Download URLs on github.com by app, for the detail page's GitHub lookup.
    var downloadURLs: [AppID: URL]
    /// Mac App Store ids from the curated catalog.
    var appStoreIDs: [AppID: Int]
    /// Every cask's download address, for the product page's download size (`DownloadSizeProbe`).
    var caskDownloadURLs: [AppID: URL]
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

    func merge() -> MergeResult {
        let now = Date.now
        // In priority order.
        let enabled = input.sources.filter(\.isEnabled)
        let caskSources = enabled.filter { $0.kind == .homebrew && capabilities(.homebrew).contains(.cask) }
        // Casks that are only command line binaries: zerobrew can install them too.
        let binaryCaskSources = enabled.filter { capabilities($0.kind).contains(.cask) }
        let formulaSources = enabled.filter { capabilities($0.kind).contains(.formula) }

        let caskInstalls30 = table(.caskInstall, .days30).countsByToken
        let toolInstalls30 = table(.installOnRequest, .days30).countsByToken

        var apps: [AppID: CatalogApp] = [:]
        apps.reserveCapacity(sources.casks.packages.count + (sources.formulae?.packages.count ?? 0))
        var aliases: [AppID: AppID] = [:]
        var downloadURLs: [AppID: URL] = [:]
        var caskDownloadURLs: [AppID: URL] = [:]

        for package in sources.casks.packages where package.kind == .cask && !package.isDisabled && !package.isFont {
            let sources = package.isZerobrewInstallable ? binaryCaskSources : caskSources
            let offers = sources.map { offer(from: $0, token: package.token, kind: .cask, version: package.version) }
            let app = makeApp(package, offers: offers, installs30: caskInstalls30[package.token])
            apps[app.id] = app
            if let url = package.downloadURL {
                caskDownloadURLs[app.id] = url
                if GitHubRepository(url: url) != nil { downloadURLs[app.id] = url }
            }
        }
        if let formulae = sources.formulae {
            for package in formulae.packages where package.kind == .formula && !package.isDisabled {
                let offers = formulaSources.map {
                    offer(from: $0, token: package.token, kind: .formula, version: package.version)
                }
                let app = makeApp(package, offers: offers, installs30: toolInstalls30[package.token])
                apps[app.id] = app
                if let url = package.downloadURL, GitHubRepository(url: url) != nil { downloadURLs[app.id] = url }
            }
        }
        for (old, current) in sources.casks.renamed where apps[.cask(old)] == nil && apps[.cask(current)] != nil {
            aliases[.cask(old)] = .cask(current)
        }
        for (old, current) in sources.formulae?.renamed ?? [:] where apps[.formula(old)] == nil && apps[.formula(current)] != nil {
            aliases[.formula(old)] = .formula(current)
        }

        // Third-party taps last: their full names never take an entry of Homebrew's own.
        let taps = tapApps()
        for (id, app) in taps.apps where apps[id] == nil {
            apps[id] = app
            guard let url = taps.downloadURLs[id] else { continue }
            if app.kind == .cask { caskDownloadURLs[id] = url }
            if GitHubRepository(url: url) != nil { downloadURLs[id] = url }
        }

        let snapshot = CatalogSnapshot(
            apps: apps,
            aliases: aliases,
            stories: stories(apps: apps, aliases: aliases),
            collections: collections(apps: apps, aliases: aliases),
            categoryIndex: categoryIndex(apps),
            analytics: analytics(apps: apps),
            generatedAt: now
        )
        var appStoreIDs: [AppID: Int] = [:]
        for (key, entry) in sources.curated.apps {
            guard let storeID = entry.appStoreID else { continue }
            let id = AppID(rawValue: key)
            appStoreIDs[aliases[id] ?? id] = storeID
        }
        return MergeResult(snapshot: snapshot, downloadURLs: downloadURLs, appStoreIDs: appStoreIDs,
                           caskDownloadURLs: caskDownloadURLs)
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
            updatedDate: isCask ? sources.updated?.casks[package.token] : sources.updated?.formulae[package.token],
            declaredLeftovers: package.zapPaths,
            offers: offers,
            searchText: Self.searchText(name: name, token: id.token, subtitle: subtitle, summary: package.desc,
                                        tags: tags, developer: developer, extra: extraNames),
            retirement: package.retirement
        )
    }

    // MARK: Metadata helpers

    private func hasCaskFlowIcon(_ token: String) -> Bool {
        iconTokens?.contains(token) ?? true
    }

    private func categories(for package: HomebrewPackage, curated: CuratedEntry?) -> [AppCategory] {
        if let explicit = curated?.categories, !explicit.isEmpty { return Self.distinct(explicit) }
        if let bulk = sources.curated.categories[package.id.rawValue], !bulk.isEmpty { return Self.distinct(bulk) }
        if package.kind == .cask, let flow = sources.caskFlow.categories[package.token], !flow.isEmpty {
            return Self.distinct(flow)
        }
        let text = [package.desc, package.names.first, package.token].compactMap { $0 }.joined(separator: " ")
        if package.isCommandLine { return CategoryMapper.guessToolCategories(text) }
        let guessed = CategoryMapper.guessAppCategories(text)
        return guessed.isEmpty ? [.other] : guessed
    }

    /// `categories` without repeats, in their order. "utilities" and "Utilities" are one category (`AppCategory`
    /// lower-cases its id); listed twice, the app would appear twice on its category page.
    static func distinct(_ categories: [AppCategory]) -> [AppCategory] {
        var seen = Set<AppCategory>()
        return categories.filter { seen.insert($0).inserted }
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

extension CatalogMerger {
    /// Appends the channel of a versioned cask ("Ghostty Tip" for `ghostty@tip`), so search results and charts don't
    /// show two identical names.
    private static func variantName(_ name: String, token: String) -> String {
        guard let at = token.firstIndex(of: "@") else { return name }
        let suffix = token[token.index(after: at)...]
        guard !suffix.isEmpty else { return name }
        let label = suffix.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { part -> String in
                let word = String(part)
                return word.first?.isNumber == true ? word : word.prefix(1).uppercased() + word.dropFirst()
            }
            .joined(separator: " ")
        if name.localizedCaseInsensitiveContains(label) { return name }
        return "\(name) \(label)"
    }
}
