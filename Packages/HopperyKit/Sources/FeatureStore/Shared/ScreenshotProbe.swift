//
//  ScreenshotProbe.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.09.26.
//

import BrewCore
import BrewDesign
import Foundation

/// Finds out whether an app has a real landscape screenshot, from the catalog's screenshots, else its enrichment's
/// (App Store listing, README, homepage).
///
/// Only definitive answers are kept for the session. A failed download answers `.unavailable` and is tried again
/// the next time it's asked (the artwork service spaces those retries). Lookups keep running when the view that
/// asked goes away.
@MainActor
final class ScreenshotProbe {
    static let shared = ScreenshotProbe()

    enum Result: Hashable, Sendable {
        /// The app has a landscape screenshot large enough to fill a card: the first without a headline set into it,
        /// else (`hasHeadline` true) the first landscape one.
        case landscape(URL, hasHeadline: Bool)
        /// No screenshot, or the first one is portrait, small or unreadable.
        case missing
        /// The first screenshot couldn't be downloaded right now; worth asking again later.
        case unavailable

        /// A landscape screenshot without a headline: the only kind a tile, hero or banner shows.
        var cleanURL: URL? {
            if case .landscape(let url, false) = self { return url }
            return nil
        }
    }

    private var results: [AppID: Result] = [:]
    private var inFlight: [AppID: Task<Result, Never>] = [:]
    /// Enrichments hit the App Store and GitHub; a page asks for a handful at a time.
    private let gate = AsyncGate(limit: 4)

    /// Looks the app up; a definitive answer is returned at once from then on.
    func result(for app: CatalogApp, model: HopperyModel) async -> Result {
        if let cached = results[app.id] { return cached }
        if let running = inFlight[app.id] { return await running.value }
        let task = Task {
            let (result, isDefinitive) = await probe(app, model: model)
            if isDefinitive { results[app.id] = result }
            inFlight[app.id] = nil
            return result
        }
        inFlight[app.id] = task
        return await task.value
    }

    /// The answer, and whether it holds for the session.
    private func probe(_ app: CatalogApp, model: HopperyModel) async -> (Result, isDefinitive: Bool) {
        await gate.acquire()
        defer { gate.release() }
        // Only the pictures, not the full enrichment: these pages ask for many apps at once.
        let screenshots = await model.screenshots(for: app.id)
        guard !screenshots.isEmpty else { return (.missing, false) }
        // The first of up to four landscape screenshots without a headline set into it (store art). When all have
        // one, the first landscape one is reported with `hasHeadline`.
        var firstLandscape: URL?
        // A failed headline check counts as store art for now, and the answer isn't kept.
        var isDefinitive = true
        for (index, url) in screenshots.prefix(4).enumerated() {
            // The artwork service caches the bytes for the card that shows the screenshot.
            guard let data = await model.services.artwork.imageData(at: url) else {
                if index == 0 { return (.unavailable, false) }
                continue
            }
            guard let size = await ImageMetrics.pixelSize(of: data), ImageMetrics.isLandscapeScreenshot(size) else {
                if index == 0, firstLandscape == nil, screenshots.count == 1 { return (.missing, true) }
                continue
            }
            if firstLandscape == nil { firstLandscape = url }
            switch await ImageMetrics.hasHeadline(data, url: url) {
            case false?: return (.landscape(url, hasHeadline: false), true)
            case true?: continue
            case nil: isDefinitive = false
            }
        }
        if let firstLandscape { return (.landscape(firstLandscape, hasHeadline: true), isDefinitive) }
        return (.missing, isDefinitive)
    }
}

/// A first-in, first-out limit on concurrent work for main-actor callers.
@MainActor
final class AsyncGate {
    private var available: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        available = max(limit, 1)
    }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty {
            available += 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}
