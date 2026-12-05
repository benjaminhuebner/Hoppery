//
//  EnrichmentService.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.09.26.
//

import BrewCore
import Foundation

/// Product page extras: Mac App Store listing, GitHub stars and releases, README description and screenshots. Cached
/// on disk and in memory (partial results retry sooner); concurrent requests for one app share one lookup.
/// `enrichment(for:hints:)` looks up again after a day; `screenshots(for:hints:)` queues separately from it.
struct EnrichmentService: Sendable {
    let session: URLSession
    let appStore: AppStoreLookup
    let github: GitHubClient
    let directory: URL
    /// Bounds parallel enrichments (the Updates page asks for many apps at once).
    let limiter = AsyncLimiter(limit: 4)
    let pictureLimiter = AsyncLimiter(limit: 3)
    let lookups = SharedTasks<AppID, AppEnrichment>()
    let pictureLookups = SharedTasks<AppID, [URL]>()
    /// Results of this session, so a page that appears again doesn't read the disk again.
    let memory = ExpiringMemory<AppID, AppEnrichment>()
    /// The same for `screenshots(for:hints:)`, which also answers from older and pictures-only results.
    let pictureMemory = ExpiringMemory<AppID, AppEnrichment>()

    static let ttl: TimeInterval = 24 * 3600
    static let partialTTL: TimeInterval = 3600
    /// How long a result is shown at once while the app is looked up again, and a complete one answers for pictures.
    static let keepLimit: TimeInterval = 30 * 24 * 3600
    static let picturesTTL: TimeInterval = 7 * 24 * 3600
    /// How long a result is reused when no source answered; such results aren't written to disk.
    static let unavailableTTL: TimeInterval = 120

    struct Hints: Sendable {
        var downloadURL: URL?
        var appStoreID: Int?
    }

    /// Bump when enrichments gain data that cached entries lack.
    static let cacheFormat = 5

    private struct CacheEntry: Codable {
        var fetchedAt: Date
        var isComplete: Bool
        var enrichment: AppEnrichment
        var format: Int
        /// A `Depth.pictures` result, which `enrichment(for:hints:)` never answers from. Nil for full results.
        var picturesOnly: Bool?

        /// How long the entry answers `screenshots(for:hints:)`.
        var picturesLifetime: TimeInterval {
            guard isComplete else { return EnrichmentService.partialTTL }
            return picturesOnly == true ? EnrichmentService.picturesTTL : EnrichmentService.keepLimit
        }
    }

    enum Depth: Sendable {
        /// Everything the product page shows.
        case full
        /// The screenshots from the App Store listing, `README.md` and the homepage; nothing from GitHub's API.
        case pictures
    }

    func enrichment(for app: CatalogApp, hints: Hints) async -> AppEnrichment {
        if let cached = cached(app.id) { return cached }
        return await lookups.run(app.id) {
            await limiter.run {
                // An earlier lookup may have finished this app while this one waited.
                if let cached = cached(app.id) { return cached }
                return await fetchEnrichment(for: app, hints: hints, depth: .full)
            }
        }
    }

    /// What an earlier lookup of any depth found, up to `keepLimit` old. No request is made.
    func keptEnrichment(for id: AppID) -> AppEnrichment? {
        if let value = memory.value(id) { return value }
        return entry(id, within: Self.keepLimit)?.enrichment
    }

    /// The app's screenshots from a kept result, else looked up without GitHub's API. Only an app on GitHub whose
    /// README has none gets the full lookup, which also searches the repository's files.
    func screenshots(for app: CatalogApp, hints: Hints) async -> [URL] {
        if let known = pictures(app.id) { return known }
        let found = await pictureLookups.run(app.id) {
            await pictureLimiter.run {
                if let known = pictures(app.id) { return known }
                return await fetchEnrichment(for: app, hints: hints, depth: .pictures).screenshots
            }
        }
        // Nothing found and nothing kept: that lookup left an app on GitHub for the full one.
        guard found.isEmpty, !Task.isCancelled, pictures(app.id) == nil,
              Self.repository(of: app, hints: hints) != nil else { return found }
        return await enrichment(for: app, hints: hints).screenshots
    }

    /// Forgets the results kept in memory; Clear Cache removes the disk copies.
    func clearMemory() {
        memory.removeAll()
        pictureMemory.removeAll()
    }

    private static func repository(of app: CatalogApp, hints: Hints) -> GitHubRepository? {
        app.homepage.flatMap(GitHubRepository.init(url:)) ?? hints.downloadURL.flatMap(GitHubRepository.init(url:))
    }

    private func fetchEnrichment(for app: CatalogApp, hints: Hints, depth: Depth) async -> AppEnrichment {
        let repository = Self.repository(of: app, hints: hints)
        // The README gives the description and screenshots the catalog lacks. Its text loads alongside the other
        // lookups; its images are probed only once the App Store has no screenshots either.
        let readmeFinder = ReadmeScreenshotFinder(session: session, github: github, directory: directory)
        let wantsScreenshots = app.screenshots.isEmpty
        let wantsDescription = depth == .full && app.longDescription?.nonBlank == nil
        let readmeRepository = wantsScreenshots || wantsDescription ? repository : nil
        let cachedReadmeShots = wantsScreenshots ? repository.flatMap { readmeFinder.cached($0) } : nil
        async let listingTask = lookupListing(app.bundleIdentifier)
        async let githubTask = lookupGitHub(depth == .full ? repository : nil)
        async let readmeTask = fetchReadme(readmeRepository, finder: readmeFinder)
        let listingLookup = await listingTask
        let githubOutcome = await githubTask
        let rawReadme = await readmeTask
        var isComplete = true
        // When no source gave a real answer (offline), nothing is written to disk, so the page recovers as soon as
        // the network is back instead of after `partialTTL`.
        var learnedAnything = false

        var result = AppEnrichment()
        if let listingLookup {
            if listingLookup.isAvailable { learnedAnything = true } else { isComplete = false }
            if let listing = listingLookup.listing {
                result.iconURL = listing.artworkURL
                result.screenshots = listing.screenshots
                result.longDescription = listing.description
                result.developer = listing.developer
                result.appStoreURL = listing.storeURL
                result.sizeBytes = listing.sizeBytes
            }
        }
        if result.appStoreURL == nil, let storeID = hints.appStoreID {
            result.appStoreURL = URL(string: "https://apps.apple.com/app/id\(storeID)")
        }

        var readme: Readme?
        if let readmeRepository, let rawReadme {
            // A README under another name needs GitHub's API: only a full lookup asks for it.
            readme = depth == .full
                ? await readmeFinder.resolveReadme(rawReadme, for: readmeRepository, repositoryStatus: githubOutcome)
                : rawReadme
            switch readme {
            case .found?, .missing?: learnedAnything = true
            case .unavailable?: isComplete = false
            case nil: break
            }
        }
        if wantsDescription, result.longDescription == nil, let readmeRepository, case .found(let text, let base)? = readme {
            let names = [app.name, readmeRepository.name, app.token]
            // A translation in the language Hoppery shows, when the repository has a whole one.
            let display = AppLocale.display
            switch await LocalizedReadme.find(for: readmeRepository, main: (text, base), target: display.language,
                                              region: display.region, github: github, session: session) {
            case .found(let translated, let translatedBase):
                result.readmeDescription = ReadmeDescription.markdown(from: translated, base: translatedBase, names: names)
            case .unavailable:
                isComplete = false
            case .none:
                break
            }
            if result.readmeDescription == nil {
                result.readmeDescription = ReadmeDescription.markdown(
                    from: LocalizedReadme.strippingTranslationNotes(text), base: base, names: names)
            }
        }

        switch githubOutcome {
        case .found(let info, let complete):
            learnedAnything = true
            result.githubRepository = info.repository
            result.githubStars = info.stars
            result.latestReleaseNotes = info.releaseNotes
            result.latestReleaseDate = info.releaseDate
            result.latestReleaseVersion = info.releaseVersion
            result.releases = info.releases
            // The repository's one line only when there's no longer description.
            if result.longDescription == nil, result.readmeDescription == nil, app.longDescription == nil,
               let description = info.description,
               !Self.isSameText(description, app.summary), !Self.isSameText(description, app.subtitle) {
                result.longDescription = description
            }
            if !complete { isComplete = false }
        case .missing:
            learnedAnything = true
        case .unavailable:
            isComplete = false
        case nil:
            break
        }

        if result.screenshots.isEmpty, wantsScreenshots, let repository {
            if let cachedReadmeShots {
                result.screenshots = cachedReadmeShots
            } else if let readme {
                switch await readmeFinder.screenshots(for: repository, readme: readme) {
                case .found(let urls, let complete):
                    result.screenshots = urls
                    if !complete { isComplete = false }
                case .unavailable:
                    isComplete = false
                }
            }
            // Nothing in the README: screenshots kept in the repository itself (one more API request).
            if result.screenshots.isEmpty, case .found? = githubOutcome {
                switch await readmeFinder.repositoryScreenshots(for: repository) {
                case .found(let urls, let complete):
                    result.screenshots = urls
                    if !complete { isComplete = false }
                case .unavailable:
                    isComplete = false
                }
            }
        }

        if wantsScreenshots, result.screenshots.isEmpty, let homepage = app.homepage {
            let finder = HomepageImageFinder(session: session)
            let excluded = Set([app.iconURL, result.iconURL].compactMap { $0 })
            switch await finder.find(homepage: homepage, excluding: excluded) {
            case .screenshots(let images):
                learnedAnything = true
                result.screenshots = images
            case .socialImage(let image):
                // Marked, so the product page's banner leaves out what is usually a share card.
                learnedAnything = true
                result.screenshots = [image]
                result.socialImage = image
            case .missing:
                learnedAnything = true
            case .unavailable:
                isComplete = false
            }
        }

        // A cancelled lookup (page closed) is never kept. One where every source failed isn't written to disk and is
        // reused only briefly.
        guard !Task.isCancelled else { return result }
        let isWorthKeeping = isComplete || learnedAnything
        switch depth {
        case .full:
            guard isWorthKeeping else {
                // No source answered (offline): what's kept stays what the app's pages show.
                let shown = entry(app.id, within: Self.keepLimit)?.enrichment ?? result
                memory.set(shown, for: app.id, until: .now.addingTimeInterval(Self.unavailableTTL))
                return shown
            }
            return store(result, for: app.id, isComplete: isComplete)
        case .pictures:
            // An app on GitHub without a picture gets the full lookup next (`screenshots(for:hints:)`). Nothing is
            // kept for it here, or that lookup would be skipped the next time.
            if isWorthKeeping, result.screenshots.isEmpty, repository != nil { return result }
            guard isWorthKeeping else {
                pictureMemory.set(result, for: app.id, until: .now.addingTimeInterval(Self.unavailableTTL))
                return result
            }
            storePictures(result, for: app.id, isComplete: isComplete)
            return result
        }
    }

    private func lookupListing(_ bundleID: String?) async -> AppStoreLookup.Lookup? {
        guard let bundleID = bundleID?.nonBlank else { return nil }
        return await appStore.lookup(bundleID: bundleID)
    }

    private func lookupGitHub(_ repository: GitHubRepository?) async -> GitHubClient.Outcome? {
        guard let repository else { return nil }
        return await github.info(for: repository)
    }

    private func fetchReadme(_ repository: GitHubRepository?,
                             finder: ReadmeScreenshotFinder) async -> Readme? {
        guard let repository else { return nil }
        return await finder.fetchRawReadme(repository)
    }

    private static func isSameText(_ lhs: String, _ rhs: String?) -> Bool {
        guard let rhs else { return false }
        return lhs.simplified == rhs.simplified
    }

    // MARK: Cache

    /// One file per app and language: the description may be a README's translation.
    private func fileURL(_ id: AppID) -> URL {
        let language = AppLocale.display.language.languageCode?.identifier ?? "en"
        let key = language == "en" ? id.rawValue : "\(id.rawValue)#\(language)"
        return directory.appending(path: key.sha256Hex.prefix(32) + ".json")
    }

    /// The entry on disk, when it has this version's format and is no older than `maxAge`.
    private func entry(_ id: AppID, within maxAge: TimeInterval) -> CacheEntry? {
        guard let data = try? Data(contentsOf: fileURL(id)),
              let entry = try? PayloadCodec.decode(CacheEntry.self, from: data),
              entry.format == Self.cacheFormat, entry.fetchedAt.addingTimeInterval(maxAge) > .now else { return nil }
        return entry
    }

    /// The current full result: a complete one for a day, a partial one for an hour.
    private func cached(_ id: AppID) -> AppEnrichment? {
        if let value = memory.value(id) { return value }
        guard let entry = entry(id, within: Self.ttl), entry.picturesOnly != true else { return nil }
        let expires = entry.fetchedAt.addingTimeInterval(entry.isComplete ? Self.ttl : Self.partialTTL)
        guard expires > .now else { return nil }
        memory.set(entry.enrichment, for: id, until: expires)
        return entry.enrichment
    }

    /// The screenshots a kept result has, when it still answers `screenshots(for:hints:)`.
    private func pictures(_ id: AppID) -> [URL]? {
        if let value = memory.value(id) ?? pictureMemory.value(id) { return value.screenshots }
        guard let entry = entry(id, within: Self.keepLimit) else { return nil }
        let expires = entry.fetchedAt.addingTimeInterval(entry.picturesLifetime)
        guard expires > .now else { return nil }
        pictureMemory.set(entry.enrichment, for: id, until: expires)
        return entry.enrichment.screenshots
    }

    /// Keeps a full result and returns what the app's pages show from now on. An incomplete result doesn't replace a
    /// complete kept one, so a page never loses its version history or screenshots to a rate limit; the kept one is
    /// looked up again after `partialTTL`.
    private func store(_ enrichment: AppEnrichment, for id: AppID, isComplete: Bool) -> AppEnrichment {
        pictureMemory.remove(id)
        if !isComplete, let kept = entry(id, within: Self.keepLimit), kept.isComplete, kept.picturesOnly != true {
            memory.set(kept.enrichment, for: id, until: .now.addingTimeInterval(Self.partialTTL))
            return kept.enrichment
        }
        let entry = CacheEntry(fetchedAt: .now, isComplete: isComplete, enrichment: enrichment, format: Self.cacheFormat)
        memory.set(enrichment, for: id, until: entry.fetchedAt.addingTimeInterval(isComplete ? Self.ttl : Self.partialTTL))
        write(entry, for: id)
        return enrichment
    }

    /// Keeps a pictures-only result. A complete full result on disk stays; anything else there is replaced.
    private func storePictures(_ enrichment: AppEnrichment, for id: AppID, isComplete: Bool) {
        let entry = CacheEntry(fetchedAt: .now, isComplete: isComplete, enrichment: enrichment, format: Self.cacheFormat,
                               picturesOnly: true)
        pictureMemory.set(enrichment, for: id, until: entry.fetchedAt.addingTimeInterval(entry.picturesLifetime))
        if let kept = self.entry(id, within: Self.keepLimit), kept.isComplete, kept.picturesOnly != true { return }
        write(entry, for: id)
    }

    private func write(_ entry: CacheEntry, for id: AppID) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? PayloadCodec.encode(entry) else { return }
        try? data.write(to: fileURL(id), options: .atomic)
    }
}
