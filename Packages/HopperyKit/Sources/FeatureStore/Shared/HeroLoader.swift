//
//  HeroLoader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 21.11.26.
//

import BrewCore
import BrewDesign
import Foundation
import Observation

/// Builds hero pages from candidate apps: in candidate order, every app with a clean landscape screenshot (no
/// headline set into it), up to `limit` pages. Pages are only appended, so the page being looked at never changes
/// under the pointer; the first one appears with its screenshot already decoded.
///
/// When no candidate has a landscape screenshot, or none is found within a few seconds, the state is the first
/// candidate as an icon card; a screenshot found later still replaces it. Without candidates the state is `.empty`.
/// One loader per page lives for the session (`HeroLoader.named`), so returning to a page shows its hero at once.
///
/// A failed download isn't taken as "no screenshot": while that left fewer than `limit` pages, the loader looks
/// again a few times with growing pauses, and again when the page asks for the same candidates later.
@MainActor
@Observable
final class HeroLoader {
    enum State: Equatable {
        /// Looking for screenshots; the hero shows its placeholder.
        case loading
        /// Pages with real screenshots, in candidate order.
        case carousel([HeroItem])
        /// No screenshot found: the first candidate as an icon card.
        case fallback(CatalogApp)
        /// No candidates at all: the page shows no hero.
        case empty

        /// Which view shows the state (pages appended to a carousel keep the same view).
        var phase: Int {
            switch self {
            case .loading: 0
            case .carousel: 1
            case .fallback: 2
            case .empty: 3
            }
        }
    }

    private(set) var state: State = .loading
    /// A lookup is running. With fewer pages than a page needs, that tells "not yet" from "there are no more".
    private(set) var isLooking = false

    /// The apps of the pages shown so far (empty while loading or for the icon fallback).
    var currentAppIDs: [AppID] {
        if case .carousel(let items) = state { return items.map(\.app.id) }
        return []
    }

    @ObservationIgnored private let limit: Int
    @ObservationIgnored private let priority: TaskPriority?
    @ObservationIgnored private let maxPixelSize: CGFloat
    @ObservationIgnored private var key: [AppID]?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts `load` calls, so a cancelled pass that ends late doesn't touch the newer pass's bookkeeping.
    @ObservationIgnored private var generation = 0
    /// The last pass found fewer pages than it could have, because downloads failed.
    @ObservationIgnored private var isIncomplete = false
    @ObservationIgnored private var lastPassEnded: Date?

    /// Pauses before looking again after downloads failed (the artwork service holds a failed URL for a minute).
    private static let retryDelays: [Duration] = [.seconds(65), .seconds(180), .seconds(600)]
    /// The page asking again for the same candidates looks again at most this often.
    private static let retryInterval: TimeInterval = 10

    private static var loaders: [String: HeroLoader] = [:]

    /// The loader for one page ("discover", "discover-trending", "category:<id>"), created on first use.
    /// - Parameters:
    ///   - maxPixelSize: the size the page decodes its hero screenshots at, so the first one is decoded ahead at
    ///     exactly that size (default: BrewDesign's `HeroCard`).
    ///   - priority: the priority of the lookups (downloads, reading the pictures); nil is the caller's. A row
    ///     further down the page looks its pictures up at `.utility`, so that work gives way to scrolling.
    static func named(
        _ name: String, limit: Int, maxPixelSize: CGFloat = HeroCard.screenshotPixelSize, priority: TaskPriority? = nil
    ) -> HeroLoader {
        if let loader = loaders[name] { return loader }
        let loader = HeroLoader(limit: limit, maxPixelSize: maxPixelSize, priority: priority)
        loaders[name] = loader
        return loader
    }

    private init(limit: Int, maxPixelSize: CGFloat, priority: TaskPriority?) {
        self.priority = priority
        self.limit = max(limit, 1)
        self.maxPixelSize = maxPixelSize
    }

    /// Starts looking for pages among `candidates` (most wanted first). Calling it again with the same candidates
    /// does nothing, unless the last pass was cut short by failed downloads; new candidates replace the pages once
    /// their lookup is done, without going back to the placeholder.
    func load(_ candidates: [CatalogApp], model: HopperyModel) {
        let key = candidates.map(\.id)
        if key == self.key {
            guard isIncomplete, !isLooking,
                  lastPassEnded.map({ Date.now.timeIntervalSince($0) >= Self.retryInterval }) ?? true else { return }
        }
        self.key = key
        generation += 1
        let generation = generation
        task?.cancel()
        task = Task(priority: priority) {
            var attempt = 0
            while !Task.isCancelled {
                await run(candidates, key: key, generation: generation, model: model)
                guard isIncomplete, attempt < Self.retryDelays.count else { break }
                try? await Task.sleep(for: Self.retryDelays[attempt])
                attempt += 1
            }
        }
    }

    private func run(_ candidates: [CatalogApp], key: [AppID], generation: Int, model: HopperyModel) async {
        isLooking = true
        defer {
            if self.generation == generation {
                isLooking = false
                lastPassEnded = .now
            }
        }
        guard let first = candidates.first else {
            isIncomplete = false
            state = .empty
            return
        }
        if state == .empty { state = .loading }
        // While nothing is shown yet, pages appear one by one; a reload keeps the old pages until it's done.
        let isFirstLoad = state == .loading
        let deadline = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, self.key == key, state == .loading else { return }
            state = .fallback(first)
        }
        defer { deadline.cancel() }

        let probe = ScreenshotProbe.shared
        let artwork = model.services.artwork
        var lookups: [Task<ScreenshotProbe.Result, Never>] = []
        var items: [HeroItem] = []
        var failedDownloads = false
        for (index, app) in candidates.enumerated() {
            // Keep a few lookups running ahead of the one awaited; the probe's gate bounds the total.
            while lookups.count < min(index + 4, candidates.count) {
                let next = candidates[lookups.count]
                lookups.append(Task(priority: priority) { await probe.result(for: next, model: model) })
            }
            let result = await lookups[index].value
            guard !Task.isCancelled else { return }
            if result == .unavailable { failedDownloads = true }
            // Store art (a headline set into the screenshot) never stands in a hero.
            guard let url = result.cleanURL else { continue }
            items.append(HeroItem(app: app, screenshotURL: url))
            if items.count == 1 {
                await ImageCache.shared.preload(url, maxPixelSize: maxPixelSize, artwork: artwork)
                guard !Task.isCancelled else { return }
            }
            if isFirstLoad { state = .carousel(items) }
            if items.count >= limit { break }
        }
        isIncomplete = failedDownloads && items.count < limit
        if items.isEmpty {
            // Pages shown before stay while their screenshots are only out of reach for now.
            if case .carousel = state, failedDownloads { return }
            state = .fallback(first)
        } else if !isFirstLoad {
            state = .carousel(items)
        }
    }
}
