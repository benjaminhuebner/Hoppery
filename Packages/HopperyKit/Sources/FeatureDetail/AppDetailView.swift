//
//  AppDetailView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The product page for one app:
///
/// 1. Header: a real screenshot as a banner when there's a usable one, then the icon, name, subtitle and developer
///    beside the actions (Get pill, "Uninstall…", "⋯") and a fixed-height status line. Share is in the toolbar.
/// 2. One row of facts: Downloads, Version, Size (Chart, License, Kind in expert mode).
/// 3. Screenshot gallery: every screenshot, the banner's too, as in the viewer (none when the banner shows the
///    only one).
/// 4. About and What's New (What's New first while an update waits), Also Installs, Setup Notes (and Commands in
///    expert mode) beside the Details column, which holds every other fact once.
/// 5. "Similar Apps" and "More from <developer>", six each.
///
/// Push it for an `AppID` on the detail `NavigationStack` (the app target registers the destination):
///
/// ```swift
/// .navigationDestination(for: AppID.self) { AppDetailView(appID: $0) }
/// ```
public struct AppDetailView: View {
    private let appID: AppID

    @EnvironmentModel private var model

    /// - Parameter appID: the app to show. Aliases (a renamed cask's old token) resolve to the canonical app.
    public init(appID: AppID) {
        self.appID = appID
    }

    public var body: some View {
        if let app = model.app(appID) {
            ProductPage(app: app)
        } else {
            ProductUnavailableView(appID: appID)
        }
    }
}

// MARK: - Page state

private struct LoadedEnrichment: Equatable {
    let appID: AppID
    let value: AppEnrichment
}

/// The download size, asked for only when the enrichment came without a size (`HopperyModel.downloadSize`).
private struct LoadedDownloadSize: Equatable {
    let appID: AppID
    /// Nil: it couldn't be told either.
    let bytes: Int64?
}

/// What's decided once, when the page first shows, so the layout never changes shape under the reader.
private struct PageLock: Equatable {
    let appID: AppID
    var headerStyle: ProductHeaderStyle
    /// The banner screenshot chosen (and checked for a headline) before the page showed.
    var verifiedBanner: URL?
    /// The page showed before its size was settled: hold a Size tile ("—") while the enrichment, and then the
    /// download size, load instead of adding one later. When neither brings a size, the tile goes: a fact without a
    /// value isn't shown.
    var reservesSize: Bool
    /// The page showed with its gallery. When it showed without one and screenshots are found afterwards, the gallery
    /// opens from the top down (`RevealLayout`) instead of appearing at once and pushing the page. No place is held
    /// for a gallery that may stay empty: close to half of the apps have no screenshots.
    var hadGallery: Bool
}

/// Which screenshot the banner shows for an app, decided before its page shows; `url` nil: no banner.
private struct BannerChoice: Equatable {
    let appID: AppID
    let url: URL?
}

/// Model queries that scan the catalog, computed once per visit (and again when the catalog changes), never in a
/// view body.
private struct PageFacts: Equatable {
    struct Key: Hashable {
        let appID: AppID
        let catalog: Date
        let showsCommandLineTools: Bool
    }

    let key: Key
    let chartRank: Int?
    let similar: [CatalogApp]
    let fromDeveloper: [CatalogApp]
}

// MARK: - Page

private struct ProductPage: View {
    let app: CatalogApp

    @EnvironmentModel private var model
    @State private var loaded: LoadedEnrichment?
    @State private var downloadSize: LoadedDownloadSize?
    @State private var lock: PageLock?
    @State private var facts: PageFacts?
    @State private var showsUninstall = false
    /// The banner, decided before the page shows: the first candidate that loaded and is usable, or none (`.some(nil)`).
    /// Nil while not decided yet.
    @State private var bannerChoice: BannerChoice?
    /// The page's width, for the banner check made before the page shows (how much of a screenshot the banner would
    /// show); not observed, so resizing the window doesn't re-render the page.
    @State private var pageWidth = BannerWidth()

    /// How long the page waits for the app's extras before showing without them; opening an app has to feel instant.
    /// What an earlier visit found is kept for a month and lands within a frame or two
    /// (`HopperyModel.keptEnrichment(for:)`), so a page visited before appears in its final shape at once. On the
    /// first visit the page shows with everything the catalog knows, and a gallery found afterwards opens under the
    /// header.
    private static let revealDeadline: Duration = .milliseconds(150)
    /// How much longer the page waits when the extras are here and only the banner's picture is still being loaded
    /// and checked: a banner stage that appears and goes away again reads as a fault. After this, the page shows with
    /// the plain header for this visit.
    private static let bannerGrace: Duration = .milliseconds(250)

    var body: some View {
        let factsKey = PageFacts.Key(
            appID: app.id,
            catalog: model.snapshot.generatedAt,
            showsCommandLineTools: model.preferences.showCommandLineTools
        )
        ScrollView {
            if let lock = lock.flatMap({ $0.appID == app.id ? $0 : nil }) {
                let enrichment = currentEnrichment
                ProductPageContent(
                    app: app,
                    enrichment: enrichment ?? .empty,
                    sizeBytes: enrichment?.sizeBytes ?? currentDownloadSize?.bytes,
                    isSizePending: isSizePending,
                    lock: lock,
                    facts: facts.flatMap { $0.key == factsKey ? $0 : nil },
                    onSkipBanner: { url in skipBanner(url) },
                    onUninstall: { showsUninstall = true }
                )
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth.value = $0 }
        .navigationTitle(app.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ProductShareButton(app: app)
            }
        }
        // The page shows the name in large type; the title still names the window and the back menu.
        .toolbar(removing: .title)
        .task(id: app.id) {
            let model = model
            let id = app.id
            // What an earlier visit found shows first, however old; the current extras are asked for alongside and
            // answer at once when the kept ones are current.
            let kept = await model.keptEnrichment(for: id)
            guard !Task.isCancelled else { return }
            async let current = model.enrichment(for: id)
            var askedForSize = false
            if let kept {
                await take(kept, factsKey: factsKey)
                guard !Task.isCancelled else { return }
                if kept.sizeBytes == nil {
                    askedForSize = true
                    await loadDownloadSize(factsKey: factsKey)
                }
            }
            let result = await current
            guard !Task.isCancelled else { return }
            if result != kept { await take(result, factsKey: factsKey) }
            guard !Task.isCancelled, result.sizeBytes == nil, !askedForSize else { return }
            await loadDownloadSize(factsKey: factsKey)
        }
        .task(id: app.id) {
            try? await Task.sleep(for: Self.revealDeadline)
            guard !Task.isCancelled else { return }
            if !isShowing, currentEnrichment != nil, currentBannerChoice == nil {
                try? await Task.sleep(for: Self.bannerGrace)
                guard !Task.isCancelled else { return }
            }
            reveal(factsKey: factsKey)
        }
        .task(id: factsKey) {
            if facts?.key != factsKey { facts = makeFacts(factsKey) }
        }
        .sheet(isPresented: $showsUninstall) {
            UninstallSheet(appID: app.id)
        }
    }

    private var isShowing: Bool { lock?.appID == app.id }

    private var currentEnrichment: AppEnrichment? {
        loaded.flatMap { $0.appID == app.id ? $0.value : nil }
    }

    private var currentDownloadSize: LoadedDownloadSize? {
        downloadSize.flatMap { $0.appID == app.id ? $0 : nil }
    }

    private var currentBannerChoice: BannerChoice? {
        bannerChoice.flatMap { $0.appID == app.id ? $0 : nil }
    }

    /// Takes over extras that arrived. While the page shows, they go in without animating the layout, since sections
    /// that slide while others fade in draw over each other (a new gallery opens by itself, `PageLock.hadGallery`).
    /// Before the page shows, the banner's picture is loaded and checked first, so the page never shows an empty
    /// banner that then fills in or goes away.
    private func take(_ enrichment: AppEnrichment, factsKey: PageFacts.Key) async {
        loaded = LoadedEnrichment(appID: app.id, value: enrichment)
        guard !isShowing else { return }
        let banner = await usableBanner(bannerCandidates(enrichment))
        guard !Task.isCancelled else { return }
        bannerChoice = BannerChoice(appID: app.id, url: banner)
        if !isSizePending { reveal(factsKey: factsKey) }
    }

    /// Neither the catalog nor the extras know the size: asks how large the download is, and shows the page if it
    /// was only waiting for that.
    private func loadDownloadSize(factsKey: PageFacts.Key) async {
        let size = LoadedDownloadSize(appID: app.id, bytes: await model.downloadSize(for: app.id))
        guard !Task.isCancelled else { return }
        downloadSize = size
        reveal(factsKey: factsKey)
    }

    /// The Size may still get a value: the enrichment hasn't arrived, or it came without one and the download size
    /// hasn't been answered yet.
    private var isSizePending: Bool {
        guard let enrichment = currentEnrichment else { return true }
        return enrichment.sizeBytes == nil && currentDownloadSize == nil
    }

    /// Fixes the header style and tile set from what's known now, and shows the page.
    private func reveal(factsKey: PageFacts.Key) {
        guard !isShowing else { return }
        if facts?.key != factsKey { facts = makeFacts(factsKey) }
        let headerStyle: ProductHeaderStyle
        var verifiedBanner: URL?
        if let choice = currentBannerChoice {
            headerStyle = choice.url.map { .banner([$0]) } ?? .plain
            verifiedBanner = choice.url
        } else {
            // Not decided in time. The catalog's own screenshots are curated, so they are tried in the page (an
            // unusable one falls back to the plain header); pictures a lookup found are not.
            let candidates = bannerCandidates(nil)
            headerStyle = candidates.isEmpty ? .plain : .banner(candidates)
        }
        let banner: URL? = if case .banner(let candidates) = headerStyle { candidates.first } else { nil }
        lock = PageLock(
            appID: app.id,
            headerStyle: headerStyle,
            verifiedBanner: verifiedBanner,
            reservesSize: isSizePending,
            hadGallery: ProductPageContent.screenshots(of: app, currentEnrichment ?? .empty).contains { $0 != banner }
        )
    }

    /// The first candidate that loads as a usable banner (`ProductBanner.isUsable`), has no headline set into it
    /// (store art) and isn't mostly empty in the band the banner shows (`BannerEmptiness`), now in the image cache,
    /// so the banner appears with its picture. A screenshot whose text couldn't be checked isn't used either.
    private func usableBanner(_ candidates: [URL]) async -> URL? {
        let artwork = model.services.artwork
        for url in candidates {
            await ImageCache.shared.preload(url, maxPixelSize: ProductBanner.maxPixelSize, artwork: artwork)
            guard !Task.isCancelled else { return nil }
            guard let image = ImageCache.shared.cachedImage(url, maxPixelSize: ProductBanner.maxPixelSize),
                  ProductBanner.isUsable(image.size) else { continue }
            let hasHeadline = await ImageMetrics.hasHeadline(at: url, artwork: artwork)
            guard !Task.isCancelled else { return nil }
            guard hasHeadline == false else { continue }
            let bannerWidth = pageWidth.value > 0 ? pageWidth.value - 2 * Theme.Spacing.pageMargin : 0
            let hasContent = await ProductBanner.hasContent(at: url, size: image.size, width: bannerWidth,
                                                            artwork: artwork)
            guard !Task.isCancelled else { return nil }
            if hasContent == true { return url }
        }
        return nil
    }

    /// A banner candidate turned out unusable while the page showed: drop it, so the next one is tried; with none
    /// left, the plain header.
    private func skipBanner(_ url: URL) {
        guard let lock, lock.appID == app.id, case .banner(let candidates) = lock.headerStyle else { return }
        let rest = candidates.filter { $0 != url }
        if rest.isEmpty {
            withBrewAnimation(Theme.Motion.fade) { self.lock?.headerStyle = .plain }
        } else {
            self.lock?.headerStyle = .banner(rest)
        }
    }

    /// Catalog screenshots first (curated), then what enrichment found, never the homepage's social image (see
    /// `allScreenshots`). The banner shows the first usable one.
    private func bannerCandidates(_ enrichment: AppEnrichment?) -> [URL] {
        var seen = Set<URL>()
        if let social = enrichment?.socialImage { seen.insert(social) }
        let all = app.screenshots + (enrichment?.screenshots ?? [])
        return Array(all.filter { seen.insert($0).inserted }.prefix(4))
    }

    private func makeFacts(_ key: PageFacts.Key) -> PageFacts {
        PageFacts(
            key: key,
            chartRank: model.chartRank(of: app.id),
            similar: SimilarApps.ranked(to: app, in: model, limit: ProductRelatedSection.shown),
            // One more than shown, so "More from" knows whether there are more than six.
            fromDeveloper: app.developer.map {
                model.apps(byDeveloper: $0, excluding: app.id, limit: ProductRelatedSection.shown + 1)
            } ?? []
        )
    }
}

// MARK: - Content

private struct ProductPageContent: View {
    let app: CatalogApp
    /// Empty while it's still on its way.
    let enrichment: AppEnrichment
    /// From the Mac App Store listing, else the download's server.
    let sizeBytes: Int64?
    /// The enrichment or the download size that may know the size is still on its way.
    let isSizePending: Bool
    let lock: PageLock
    let facts: PageFacts?
    let onSkipBanner: (URL) -> Void
    let onUninstall: () -> Void

    @EnvironmentModel private var model
    @Environment(\.screenshotViewer) private var viewer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A gallery that came after the page showed has opened (`PageLock.hadGallery`).
    @State private var hasOpenedLateGallery = false

    var body: some View {
        let subtitle = app.subtitle ?? app.summary
        let screenshots = galleryScreenshots
        let galleryProgress: CGFloat = lock.hadGallery || hasOpenedLateGallery ? 1 : 0
        let releaseMatchesCatalog = enrichment.latestReleaseMatches(app.version)

        // One rhythm for the whole page: the header and its facts row, then the screenshots and the columns 48 pt
        // under the block before (`ProductLayout.blockGap`), then each section after a hairline 48 pt below the one
        // before and 28 pt above its title (`SectionDivider`).
        LazyVStack(alignment: .leading, spacing: 0) {
            // The header ends in the fixed status line, so the facts row sits close under it.
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ProductHeader(
                    app: app,
                    style: lock.headerStyle,
                    verifiedBanner: lock.verifiedBanner,
                    info: ProductTitleInfo(
                        subtitle: subtitle,
                        developer: app.developer ?? enrichment.developer,
                        linksDeveloper: app.developer != nil,
                        appStoreURL: enrichment.appStoreAppURL
                    ),
                    onSkipBanner: onSkipBanner,
                    onOpenBanner: openScreenshot,
                    onUninstall: onUninstall
                )
                ProductMetrics(
                    app: app,
                    chartRank: facts?.chartRank,
                    sizeBytes: sizeBytes,
                    reservesSize: lock.reservesSize && isSizePending,
                    // The GitHub date only describes the catalog version when the release is that version.
                    releaseDate: releaseMatchesCatalog ? enrichment.latestReleaseDate : nil
                )
            }
            .padding(.horizontal, Theme.Spacing.pageMargin)

            if !screenshots.isEmpty {
                RevealLayout(progress: galleryProgress) {
                    ProductScreenshots(app: app, urls: screenshots, viewerURLs: allScreenshots, bannerURL: bannerURL)
                        .padding(.top, ProductLayout.blockGap)
                }
                .clipped()
                .opacity(galleryProgress)
            }

            ProductColumnsLayout {
                ProductMainColumn(
                    app: app,
                    expertMode: model.preferences.expertMode,
                    editorsNote: app.editorsNote?.nonBlank,
                    description: description(subtitle: subtitle),
                    whatsNew: whatsNew(),
                    releases: enrichment.releases,
                    githubRepository: enrichment.githubRepository
                )
                ProductDetailsCard(
                    app: app,
                    developer: ProductDeveloper(name: app.developer ?? enrichment.developer,
                                                linksDeveloper: app.developer != nil),
                    githubRepository: enrichment.githubRepository,
                    githubStars: enrichment.githubStars,
                    appStoreURL: enrichment.appStoreAppURL
                )
                ProductColumnsLayout.StackedHairline()
            }
            .padding(.horizontal, Theme.Spacing.pageMargin)
            .padding(.top, ProductLayout.blockGap)

            if let facts, !facts.similar.isEmpty {
                SectionDivider(inset: Theme.Spacing.pageMargin)
                ProductRelatedSection(
                    title: "Similar Apps",
                    seeAll: app.category.map { .category($0, kind: app.listedKind) },
                    apps: facts.similar
                )
            }
            if let developer = app.developer, let facts, !facts.fromDeveloper.isEmpty {
                SectionDivider(inset: Theme.Spacing.pageMargin)
                ProductRelatedSection(
                    title: "More from \(developer)",
                    seeAll: facts.fromDeveloper.count > ProductRelatedSection.shown ? .developer(developer) : nil,
                    apps: Array(facts.fromDeveloper.prefix(ProductRelatedSection.shown))
                )
            }
        }
        .padding(.top, Theme.Spacing.pageTop)
        .padding(.bottom, Theme.Spacing.pageBottom)
        .onChange(of: screenshots.isEmpty) { _, isEmpty in
            // Screenshots found after the page showed: the gallery is in the page at no height, and opens. With
            // Reduce Motion it is simply there.
            guard !isEmpty, !lock.hadGallery, !hasOpenedLateGallery else { return }
            if reduceMotion {
                hasOpenedLateGallery = true
            } else {
                withAnimation(Theme.Motion.smooth) { hasOpenedLateGallery = true }
            }
        }
        #if DEBUG
        .screenshotViewerLaunchArguments(urls: allScreenshots, placeholders: viewerPlaceholders)
        #endif
    }

    /// The picture the banner shows (or is checking), if the header has one.
    private var bannerURL: URL? {
        guard case .banner(let candidates) = lock.headerStyle else { return nil }
        return candidates.first
    }

    /// What the viewer shows for each screenshot until it has loaded at full size: the copy the page already
    /// decoded (the gallery's thumbnails, the banner's and a single screenshot's large copies), like a click would.
    private var viewerPlaceholders: [URL: RemoteImagePlaceholder] {
        let gallery = galleryScreenshots
        let single = Set(gallery).count == 1 ? gallery.first : nil
        return ProductScreenshots.viewerPlaceholders(for: allScreenshots,
                                                      large: [bannerURL, single].compactMap(\.self))
    }

    /// Every screenshot of the app: curated or developer screenshots win; otherwise what enrichment found (Mac App
    /// Store, GitHub README, images on the homepage). Never the homepage's social image: a share card made for link
    /// previews isn't a picture of the app.
    private var allScreenshots: [URL] { Self.screenshots(of: app, enrichment) }

    static func screenshots(of app: CatalogApp, _ enrichment: AppEnrichment) -> [URL] {
        guard app.screenshots.isEmpty else { return app.screenshots }
        guard let social = enrichment.socialImage else { return enrichment.screenshots }
        return enrichment.screenshots.filter { $0 != social }
    }

    /// The gallery under the facts row: every screenshot, the banner's too, so it shows exactly what its viewer pages
    /// through. Only when the banner's is the app's one screenshot is there no gallery: it would show the same
    /// picture again right under it.
    private var galleryScreenshots: [URL] {
        let urls = allScreenshots
        guard let bannerURL, urls.allSatisfy({ $0 == bannerURL }) else { return urls }
        return []
    }

    /// The banner was clicked: the viewer opens on that screenshot, with every other one beside it, each starting
    /// from the copy the page already has.
    private func openScreenshot(_ url: URL) {
        var urls = allScreenshots
        if !urls.contains(url) { urls.insert(url, at: 0) }
        let gallery = galleryScreenshots
        let single = Set(gallery).count == 1 ? gallery.first : nil
        viewer?.present(.init(
            urls: urls,
            startIndex: urls.firstIndex(of: url) ?? 0,
            placeholders: ProductScreenshots.viewerPlaceholders(for: urls, large: [url, single].compactMap(\.self))
        ))
    }

    /// The curated description, else the Mac App Store's, else the GitHub README's (as Markdown), else the
    /// repository's one line or the Homebrew summary, unless that would repeat the subtitle.
    private func description(subtitle: String?) -> ProductAbout.Description? {
        if let text = [app.longDescription, enrichment.longDescription].lazy.compactMap({ $0?.nonBlank }).first {
            return text == subtitle ? nil : .plain(text)
        }
        if let readme = enrichment.readmeDescription?.nonBlank {
            return .markdown(readme)
        }
        guard let summary = app.summary?.nonBlank, summary != subtitle else { return nil }
        return .plain(summary)
    }

    /// Notes that belong to a known version: a GitHub release whose tag is the pending update's version, or one whose
    /// tag is the catalog version. The notes come from the version history when it has that release (they keep
    /// their links there), else from the latest release.
    private func whatsNew() -> ProductWhatsNew.Content? {
        let githubNotes = enrichment.latestReleaseNotes?.nonBlank
        let latest = enrichment.releases.first { $0.tag == enrichment.latestReleaseVersion }
        let notes = latest?.notes?.nonBlank ?? githubNotes

        if let update = model.updates[app.id], model.installedPackage(for: app.id) != nil,
           let available = update.availableVersion, let notes, enrichment.latestReleaseMatches(available) {
            return .init(version: available, date: enrichment.latestReleaseDate, notes: notes, isPendingUpdate: true)
        }
        if let notes, let version = app.version, enrichment.latestReleaseMatches(version) {
            return .init(version: version, date: enrichment.latestReleaseDate, notes: notes, isPendingUpdate: false)
        }
        return nil
    }
}

/// About and What's New (or the Version History), Also Installs, Setup Notes and (expert mode) Commands. While an
/// update waits, What's New comes first.
private struct ProductMainColumn: View {
    let app: CatalogApp
    let expertMode: Bool
    let editorsNote: String?
    let description: ProductAbout.Description?
    let whatsNew: ProductWhatsNew.Content?
    let releases: [AppRelease]
    let githubRepository: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DividedSections {
                if let whatsNew, whatsNew.isPendingUpdate {
                    ProductWhatsNew(content: whatsNew, history: history)
                    ProductAbout(editorsNote: editorsNote, description: description)
                } else {
                    ProductAbout(editorsNote: editorsNote, description: description)
                    if let whatsNew {
                        ProductWhatsNew(content: whatsNew, history: history)
                            .transition(.opacity)
                    } else if let history, history.releases.contains(where: { $0.notes?.nonBlank != nil }) {
                        // No release matches the version Homebrew installs: the history still shows what the app's
                        // releases brought, newest first. Releases without any notes say nothing the facts row
                        // doesn't, so then there's no section.
                        ProductVersionHistorySection(history: history)
                            .transition(.opacity)
                    }
                }
                ProductInformation(app: app)
                if let caveats = app.caveats?.nonBlank {
                    ProductCaveats(caveats: caveats, expertMode: expertMode)
                }
                if expertMode {
                    ProductCommands(app: app)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var history: VersionHistory? {
        releases.isEmpty ? nil : VersionHistory(appName: app.name, releases: releases,
                                                 releasesPage: githubRepository?.appending(path: "releases"))
    }
}

// MARK: - Similar apps

/// "Similar Apps": the apps that share the most categories with this one first, then those in its most specific
/// shared category (the one with the fewest apps), then the most downloaded. A menu bar productivity app gets menu bar
/// apps about productivity before the office suites that top Productivity alone. Channel variants are left out
/// (`apps(in:)`).
enum SimilarApps {
    static func ranked(to app: CatalogApp, in model: HopperyModel, limit: Int) -> [CatalogApp] {
        var categories: [AppCategory] = []
        for category in app.categories where !categories.contains(category) { categories.append(category) }
        guard !categories.isEmpty, limit > 0 else { return [] }
        struct Candidate {
            let app: CatalogApp
            var shared: Int
            /// Apps in the smallest category it shares with the app.
            var smallest: Int
        }
        var candidates: [AppID: Candidate] = [:]
        for category in categories {
            let size = model.appCount(in: category, kind: app.listedKind)
            for other in model.apps(in: category, kind: app.listedKind) where other.id != app.id {
                if var known = candidates[other.id] {
                    known.shared += 1
                    known.smallest = min(known.smallest, size)
                    candidates[other.id] = known
                } else {
                    candidates[other.id] = Candidate(app: other, shared: 1, smallest: size)
                }
            }
        }
        let ranked = candidates.values.sorted { lhs, rhs in
            if lhs.shared != rhs.shared { return lhs.shared > rhs.shared }
            if lhs.smallest != rhs.smallest { return lhs.smallest < rhs.smallest }
            let left = lhs.app.installs30d ?? 0
            let right = rhs.app.installs30d ?? 0
            if left != right { return left > right }
            return lhs.app.id.rawValue < rhs.app.id.rawValue
        }
        return ranked.prefix(limit).map(\.app)
    }
}

// MARK: - Unavailable

/// Loading, error and not-found states when the app isn't in the catalog (yet).
private struct ProductUnavailableView: View {
    let appID: AppID

    @EnvironmentModel private var model

    var body: some View {
        switch model.catalogPhase {
        case .idle, .loading:
            LoadingStateView("Loading…", layout: .product)
                .padding(.horizontal, Theme.Spacing.pageMargin)
                .padding(.top, Theme.Spacing.pageTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .failed(let message):
            ErrorStateView(message: message) {
                await model.refreshCatalog(policy: .reload)
            }
        case .loaded:
            if appID.kind == .formula, !model.preferences.showCommandLineTools {
                ExpertModeRequiredState("\(appID.token) is a command line tool. Those are part of expert mode.")
            } else {
                EmptyStateView(
                    "App Not Found",
                    systemImage: "questionmark.app.dashed",
                    message: "“\(appID.token)” isn’t available anymore. It may have been removed."
                )
            }
        }
    }
}

// MARK: - Previews

#Preview("Installed, update available") {
    NavigationStack {
        AppDetailView(appID: .cask("iterm2"))
    }
    .environment(HopperyModel.preview())
    .frame(width: 1100, height: 1000)
}

#Preview("Not installed, dark") {
    NavigationStack {
        AppDetailView(appID: .cask("ghostty"))
    }
    .environment(HopperyModel.preview())
    .frame(width: 1100, height: 1000)
    .preferredColorScheme(.dark)
}

#Preview("Installing, expert mode") {
    let model = HopperyModel.preview(expertMode: true)
    model.previewStartInstall(.cask("raycast"))
    return NavigationStack {
        AppDetailView(appID: .cask("raycast"))
    }
    .environment(model)
    .frame(width: 1100, height: 1000)
}

#Preview("Command line tool, narrow") {
    NavigationStack {
        AppDetailView(appID: .formula("jq"))
    }
    .environment(HopperyModel.preview(expertMode: true))
    .frame(width: 700, height: 1000)
}

#Preview("Not found") {
    NavigationStack {
        AppDetailView(appID: .cask("does-not-exist"))
    }
    .environment(HopperyModel.preview())
    .frame(width: 800, height: 500)
}
