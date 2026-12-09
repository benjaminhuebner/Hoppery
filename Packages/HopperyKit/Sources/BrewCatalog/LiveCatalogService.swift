//
//  LiveCatalogService.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.07.26.
//

import BrewCore
import Foundation
import Synchronization

/// The production `CatalogService`: Homebrew API and analytics, the Hoppery API (bundled copy as fallback),
/// CaskFlow data and local third-party taps, merged into one snapshot. Downloads are cached normalized with their
/// ETag/Last-Modified, so `.cachedOnly` launches skip re-parsing 20+ MB of JSON and refreshes are cheap 304s.
public final class LiveCatalogService: CatalogService, DownloadSizeService {
    /// Freshness windows for `.preferCache`.
    private enum MaxAge {
        static let homebrew: TimeInterval = 15 * 60
        static let analytics: TimeInterval = 6 * 3600
        static let curated: TimeInterval = 6 * 3600
        static let caskFlow: TimeInterval = 24 * 3600
    }

    private static let caskURL = URL(string: "https://formulae.brew.sh/api/cask.json")!
    private static let formulaURL = URL(string: "https://formulae.brew.sh/api/formula.json")!

    private let http: CatalogHTTPClient
    private let appStore: AppStoreLookup
    private let enrichmentService: EnrichmentService
    private let downloadSizes: DownloadSizeProbe
    private let seedLoader: @Sendable () -> APISeed

    private struct MergeHints {
        var downloadURLs: [AppID: URL] = [:]
        var appStoreIDs: [AppID: Int] = [:]
        var caskDownloadURLs: [AppID: URL] = [:]
    }

    private let hints = Mutex(MergeHints())

    public convenience init(cacheDirectory: URL = ShellEnvironment.cachesDirectory.appending(path: "Catalog"),
                            session: URLSession = .brewCatalog) {
        self.init(cacheDirectory: cacheDirectory, session: session, seed: { APISeed.bundled })
    }

    init(cacheDirectory: URL, session: URLSession, seed: @escaping @Sendable () -> APISeed) {
        let store = CatalogDiskStore(directory: cacheDirectory)
        store.ensureDirectory()
        http = CatalogHTTPClient(session: session, store: store)
        appStore = AppStoreLookup(directory: cacheDirectory.appending(path: "AppStore", directoryHint: .isDirectory),
                                  session: session)
        enrichmentService = EnrichmentService(
            session: session, appStore: appStore, github: GitHubClient(session: session),
            directory: cacheDirectory.appending(path: "Enrichment", directoryHint: .isDirectory)
        )
        downloadSizes = DownloadSizeProbe(
            session: session, directory: cacheDirectory.appending(path: "DownloadSizes", directoryHint: .isDirectory)
        )
        seedLoader = seed
    }

    // MARK: CatalogService

    public func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot {
        let sources = try await loadSources(input, policy: policy)
        try Task.checkCancellation()
        let result = await Self.merge(input: input, sources: sources)
        hints.withLock {
            $0 = MergeHints(downloadURLs: result.downloadURLs, appStoreIDs: result.appStoreIDs,
                            caskDownloadURLs: result.caskDownloadURLs)
        }
        return result.snapshot
    }

    public func enrichment(for app: CatalogApp) async -> AppEnrichment {
        await enrichmentService.enrichment(for: app, hints: enrichmentHints(for: app.id))
    }

    public func keptEnrichment(for app: CatalogApp) async -> AppEnrichment? {
        enrichmentService.keptEnrichment(for: app.id)
    }

    public func screenshots(for app: CatalogApp) async -> [URL] {
        guard app.screenshots.isEmpty else { return app.screenshots }
        return await enrichmentService.screenshots(for: app, hints: enrichmentHints(for: app.id))
    }

    private func enrichmentHints(for id: AppID) -> EnrichmentService.Hints {
        hints.withLock { EnrichmentService.Hints(downloadURL: $0.downloadURLs[id], appStoreID: $0.appStoreIDs[id]) }
    }

    public func clearCache() async {
        http.clearMemory()
        enrichmentService.clearMemory()
        downloadSizes.clearMemory()
        http.store.removeAll()
        await appStore.clear()
    }

    // MARK: DownloadSizeService

    /// Asks the server a cask downloads from how large the file is. Nil for formulae, for casks without a known
    /// download address, and before the first snapshot.
    public func downloadSize(for app: CatalogApp) async -> Int64? {
        guard let url = hints.withLock({ $0.caskDownloadURLs[app.id] }) else { return nil }
        return await downloadSizes.size(of: url)
    }

    // MARK: Loading

    @concurrent
    private static func merge(input: CatalogBuildInput, sources: CatalogSources) async -> MergeResult {
        CatalogMerger(input: input, sources: sources).merge()
    }

    private func loadSources(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSources {
        async let casks = http.load(casksResource, policy: policy)
        async let formulae = loadFormulae(input, policy: policy)
        async let analytics = loadAnalytics(includeFormulae: input.includeCommandLineTools, policy: policy)
        async let curated = loadCurated(base: input.apiBaseURL, policy: policy)
        async let caskFlow = try? http.load(caskFlowCategoriesResource, policy: policy)
        async let addedDates = try? http.load(caskFlowAddedDatesResource, policy: policy)
        async let updated = try? http.load(apiResource(APIUpdated.self, "updated", base: input.apiBaseURL),
                                           policy: policy)

        let caskIndex: PackageIndex
        do {
            caskIndex = try await casks
        } catch {
            if error.isCancellation { throw error }
            switch policy {
            case .cachedOnly:
                // First launch: nothing cached yet. Taps can still be shown; the network refresh follows.
                caskIndex = .empty
            case .preferCache, .reload:
                catalogLog.error("Cask index unavailable: \(String(describing: error), privacy: .public)")
                // Only the reason: the model and onboarding put their own "Couldn’t load …" in front of it.
                throw BrewError.network(error.brewMessage)
            }
        }
        return await CatalogSources(
            casks: caskIndex,
            formulae: formulae,
            analytics: analytics,
            curated: curated,
            caskFlow: caskFlow ?? .empty,
            addedDates: addedDates ?? [:],
            updated: updated
        )
    }

    /// The formula index when command line tools are on. A failure leaves them out of the snapshot instead of
    /// failing the whole catalog, but is logged.
    private func loadFormulae(_ input: CatalogBuildInput, policy: CachePolicy) async -> PackageIndex? {
        guard input.includeCommandLineTools else { return nil }
        do {
            return try await http.load(formulaeResource, policy: policy)
        } catch {
            // `.cachedOnly` with nothing cached is expected on first launch; a network refresh follows.
            if !error.isCancellation, policy != .cachedOnly {
                catalogLog.error("Formula index unavailable: \(String(describing: error), privacy: .public)")
            }
            return nil
        }
    }

    private func loadAnalytics(includeFormulae: Bool, policy: CachePolicy) async -> [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] {
        let endpoints: [AnalyticsEndpoint] = includeFormulae ? [.caskInstall, .installOnRequest] : [.caskInstall]
        return await withTaskGroup(of: (AnalyticsEndpoint, ChartPeriod, AnalyticsTable?).self) { group in
            for endpoint in endpoints {
                for period in ChartPeriod.allCases {
                    let resource = analyticsResource(endpoint, period)
                    group.addTask { (endpoint, period, try? await self.http.load(resource, policy: policy)) }
                }
            }
            var result: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [:]
            for await (endpoint, period, table) in group {
                if let table { result[endpoint, default: [:]][period] = table }
            }
            return result
        }
    }

    /// The Hoppery API's files, each the newer of the downloaded and the bundled copy, as the curated catalog with its
    /// texts in the language Hoppery shows (the cache keeps every language).
    private func loadCurated(base: URL, policy: CachePolicy) async -> CuratedCatalog {
        async let casks = try? http.load(apiResource(APICasks.self, "casks", base: base, timeout: 30), policy: policy)
        async let formulae = try? http.load(apiResource(APIFormulae.self, "formulae", base: base), policy: policy)
        async let discover = try? http.load(apiResource(APIDiscover.self, "discover", base: base), policy: policy)
        let seed = seedLoader()
        let catalog = await APICatalog.curated(casks: Self.newer(casks, seed.casks, \.updatedAt),
                                               formulae: Self.newer(formulae, seed.formulae, \.updatedAt),
                                               discover: Self.newer(discover, seed.discover, \.updatedAt), now: .now)
        return catalog.localized(to: AppLocale.display.language)
    }

    private static func newer<Value>(_ remote: Value?, _ seed: Value?, _ date: KeyPath<Value, Date>) -> Value? {
        guard let remote, let seed else { return remote ?? seed }
        return seed[keyPath: date] > remote[keyPath: date] ? seed : remote
    }

    // MARK: Resources

    // A key's version suffix goes up when the normalized shape or the filter changes: a 304 for the unchanged
    // download would otherwise keep serving the index built by the old rules.

    private var casksResource: CachedResource<PackageIndex> {
        CachedResource(key: "casks-v3", url: Self.caskURL, maxAge: MaxAge.homebrew, timeout: 120) {
            try HomebrewNormalizer.decodeCasks($0)
        }
    }

    private var formulaeResource: CachedResource<PackageIndex> {
        CachedResource(key: "formulae-v2", url: Self.formulaURL, maxAge: MaxAge.homebrew, timeout: 180) {
            try HomebrewNormalizer.decodeFormulae($0)
        }
    }

    private func analyticsResource(_ endpoint: AnalyticsEndpoint,
                                   _ period: ChartPeriod) -> CachedResource<AnalyticsTable> {
        CachedResource(key: "analytics-\(endpoint.rawValue)-\(period.rawValue)-v1", url: endpoint.url(period),
                       maxAge: MaxAge.analytics, timeout: 30) {
            try HomebrewAnalytics.decode($0)
        }
    }

    private func apiResource<Value: Codable & Sendable>(_ type: Value.Type, _ name: String, base: URL,
                                                        timeout: TimeInterval = 20) -> CachedResource<Value> {
        let url = HopperyAPI.fileURL(name, base: base)
        return CachedResource(key: "api-\(name)-\(url.absoluteString.sha256Hex.prefix(12))-v1", url: url,
                              maxAge: MaxAge.curated, timeout: timeout) {
            try JSONDecoder.brew.decode(Value.self, from: $0)
        }
    }

    private var caskFlowCategoriesResource: CachedResource<CaskFlowData> {
        CachedResource(key: "caskflow-categories-v1", url: HopperyAPI.caskFlowCategoriesURL, maxAge: MaxAge.caskFlow,
                       timeout: 30) {
            try CaskFlow.decodeCategories($0)
        }
    }

    private var caskFlowAddedDatesResource: CachedResource<[String: Date]> {
        CachedResource(key: "caskflow-added-v1", url: HopperyAPI.caskFlowAddedDatesURL, maxAge: MaxAge.caskFlow,
                       timeout: 30) {
            try CaskFlow.decodeAddedDates($0)
        }
    }
}
