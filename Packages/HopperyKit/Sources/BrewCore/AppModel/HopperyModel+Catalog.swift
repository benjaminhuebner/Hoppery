//
//  HopperyModel+Catalog.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.07.26.
//

import Foundation

extension HopperyModel {
    // MARK: - Catalog

    func buildInput() -> CatalogBuildInput {
        var capabilities: [SourceKind: Set<PackageKind>] = [:]
        for kind in [SourceKind.zerobrew, .homebrew] {
            let status = managerStatus[kind]
            if let status, status.isInstalled, !status.supportedKinds.isEmpty {
                capabilities[kind] = status.supportedKinds
            } else {
                // Not installed yet: assume the documented capabilities so the store isn't empty.
                capabilities[kind] = kind == .homebrew ? [.cask, .formula] : [.formula]
            }
        }
        return CatalogBuildInput(
            sources: sources,
            managerCapabilities: capabilities,
            includeCommandLineTools: preferences.showCommandLineTools,
            apiBaseURL: preferences.apiBaseURL,
            tapCatalog: tapCatalog
        )
    }

    /// Also reads the third-party taps again when that is due (`refreshTapsIfDue`), alongside; their apps join the
    /// snapshot with the rebuild that follows a change.
    public func refreshCatalog(policy: CachePolicy = .preferCache) async {
        refreshTapsIfDue(policy)
        isRefreshingCatalog = true
        defer { isRefreshingCatalog = false }
        catalogRefreshStarted &+= 1
        let generation = catalogRefreshStarted
        let previousPhase = catalogPhase
        if snapshot.isEmpty { catalogPhase = .loading }
        do {
            let fresh = try await services.catalog.loadSnapshot(buildInput(), policy: policy)
            try Task.checkCancellation()
            // A refresh that started later (e.g. after a settings change) already committed; this result is older.
            guard generation > catalogRefreshCommitted else { return }
            catalogRefreshCommitted = generation
            snapshot = fresh
            catalogPhase = .loaded
            await refreshExternalApps()
        } catch {
            if error.isCancellation {
                // Don't leave a spinner behind that nothing will end.
                if catalogPhase == .loading { catalogPhase = previousPhase }
                return
            }
            guard generation > catalogRefreshCommitted else { return }
            if snapshot.isEmpty {
                catalogPhase = .failed(error.brewMessage)
            } else {
                showBanner(String(localized: "Couldn’t load the latest apps. \(error.brewMessage)", bundle: #bundle,
                                  comment: "%@ is the reason."), kind: .problem)
            }
        }
    }

    /// Re-merges the snapshot after sources or visibility settings changed. Coalesces rapid calls.
    public func rebuildSnapshot() {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await self?.refreshCatalog(policy: .preferCache)
        }
    }

    /// Expert mode on or off. It brings the formulae with it, so the store is rebuilt.
    public func setExpertMode(_ on: Bool) {
        guard preferences.expertMode != on else { return }
        preferences.expertMode = on
        rebuildSnapshot()
    }

    // MARK: - Detail extras

    /// Not cached here: the catalog service caches each result and shares one lookup between pages that ask for the
    /// same app at the same time.
    public func enrichment(for id: AppID) async -> AppEnrichment {
        guard let app = app(id) else { return .empty }
        return await services.catalog.enrichment(for: app)
    }

    /// What an earlier lookup found for the app, however old (the catalog service keeps it for a month): the product
    /// page shows it at once, so a page visited before opens in its final shape, and then asks `enrichment(for:)`.
    public func keptEnrichment(for id: AppID) async -> AppEnrichment? {
        guard let app = app(id) else { return nil }
        return await services.catalog.keptEnrichment(for: app)
    }

    /// The app's screenshots for a page that shows one picture per app (`CatalogService.screenshots(for:)`).
    public func screenshots(for id: AppID) async -> [URL] {
        guard let app = app(id) else { return [] }
        return await services.catalog.screenshots(for: app)
    }

    /// The size for a product page whose enrichment brought none: for a cask, what the server it downloads from
    /// reports (`DownloadSizeService`), or nil. Only the product page asks, and only then: the probe is a request to
    /// the vendor's server.
    public func downloadSize(for id: AppID) async -> Int64? {
        guard let app = app(id) else { return nil }
        guard let service = services.catalog as? any DownloadSizeService else { return nil }
        return await service.downloadSize(for: app)
    }

    public func artworkRequest(for app: CatalogApp) -> ArtworkRequest {
        ArtworkRequest(
            appID: app.id,
            name: app.name,
            iconURL: app.iconURL,
            bundleIdentifier: installed[app.id]?.bundleIdentifier ?? app.bundleIdentifier,
            appPath: installed[app.id]?.appPath ?? externallyInstalled[app.id],
            // A Mac app from a tap has no icon in the catalog: its repository and homepage may show its own.
            iconPages: app.iconURL == nil && app.id.tap != nil && !app.isCommandLine
                ? [app.repository, app.homepage].compactMap { $0 } : []
        )
    }

    // MARK: - Artifact index

    /// `[lowercased .app bundle name: cask]`. Several casks can install the same bundle (firefox, firefox@beta,
    /// firefox@esr), so the owner is fixed instead of depending on dictionary order: Homebrew's own casks before a
    /// third-party tap's, tokens without "@" first, then the more popular cask, then the id.
    nonisolated static func artifactIndex(for apps: some Sequence<CatalogApp>) -> [String: AppID] {
        var owners: [String: CatalogApp] = [:]
        for app in apps where app.kind == .cask {
            for artifact in app.appArtifacts {
                let key = URL(fileURLWithPath: artifact).lastPathComponent.lowercased()
                if let current = owners[key], !ownsArtifact(app, over: current) { continue }
                owners[key] = app
            }
        }
        return owners.mapValues(\.id)
    }

    private nonisolated static func ownsArtifact(_ a: CatalogApp, over b: CatalogApp) -> Bool {
        let aTap = a.id.tap != nil, bTap = b.id.tap != nil
        if aTap != bTap { return !aTap }
        let aVariant = a.token.contains("@"), bVariant = b.token.contains("@")
        if aVariant != bVariant { return !aVariant }
        let aInstalls = a.installs30d ?? 0, bInstalls = b.installs30d ?? 0
        if aInstalls != bInstalls { return aInstalls > bInstalls }
        return a.id.rawValue < b.id.rawValue
    }
}
