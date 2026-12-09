//
//  SampleUpdateDates.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.12.26.
//

#if DEBUG
import BrewCore
import Foundation

/// `-debugSampleUpdateDates YES`: every app the catalog has no new-version date for gets a made-up one within the
/// last four weeks, so Recently Updated shows without the API's `updated.json`.
nonisolated struct SampleUpdateDates: CatalogService, DownloadSizeService {
    let base: any CatalogService

    func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot {
        var snapshot = try await base.loadSnapshot(input, policy: policy)
        let now = Date.now
        for (id, app) in snapshot.apps where app.updatedDate == nil {
            // The same date on every launch: `hashValue` changes between runs.
            let seed = id.rawValue.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF }
            snapshot.apps[id]?.updatedDate = now.addingTimeInterval(-Double(seed % (28 * 24)) * 3600)
        }
        return snapshot
    }

    func enrichment(for app: CatalogApp) async -> AppEnrichment { await base.enrichment(for: app) }
    func keptEnrichment(for app: CatalogApp) async -> AppEnrichment? { await base.keptEnrichment(for: app) }
    func screenshots(for app: CatalogApp) async -> [URL] { await base.screenshots(for: app) }
    func clearCache() async { await base.clearCache() }

    func downloadSize(for app: CatalogApp) async -> Int64? {
        await (base as? any DownloadSizeService)?.downloadSize(for: app)
    }
}
#endif
