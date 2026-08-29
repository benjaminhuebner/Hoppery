//
//  HopperyModel+Installed.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.08.26.
//

import AppKit
import Foundation

extension HopperyModel {
    // MARK: - Installed apps and updates

    func refreshInstalled() async {
        // Every operation that ends reads the installed apps again (`afterChange`, the update batch's `finishRun`):
        // the moment to turn a failure Homebrew's tap trust caused into the question about that tap.
        askAboutUntrustedTaps()
        installedRefreshStarted &+= 1
        let generation = installedRefreshStarted
        installedRefreshesRunning += 1
        isRefreshingInstalled = true
        defer {
            installedRefreshesRunning -= 1
            if installedRefreshesRunning == 0 { isRefreshingInstalled = false }
        }

        // A blocked manager refuses its queries; its entries are kept (see below) until it runs again.
        let installedBackends = services.backends.filter { managerStatus[$0.key]?.isUsable == true }
        let found = await withTaskGroup(of: (SourceKind, [InstalledPackage]?).self) { group in
            for (kind, backend) in installedBackends {
                group.addTask { (kind, try? await backend.installedPackages()) }
            }
            var out: [SourceKind: [InstalledPackage]] = [:]
            for await (kind, packages) in group {
                if let packages { out[kind] = packages }
            }
            return out
        }

        // Cancelled queries return nothing, which doesn't mean nothing is installed: keep the current state.
        guard !Task.isCancelled else { return }
        // A refresh that started later already committed newer data. (So when an operation's own refresh
        // returns, a result that started after its work finished has been committed.)
        guard generation > installedRefreshCommitted else { return }
        installedRefreshCommitted = generation
        installedRefreshedAt = .now

        // Keep previous entries for a backend whose query failed, so a hiccup doesn't hide apps.
        var merged: [AppID: InstalledPackage] = [:]
        let priority = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ($1.id, $0) })
        func rank(_ pkg: InstalledPackage) -> Int { priority[pkg.sourceID] ?? Int.max }
        var all: [InstalledPackage] = []
        for kind in [SourceKind.zerobrew, .homebrew] {
            if let list = found[kind] {
                all += list
            } else {
                all += installed.values.filter { sourceKind(of: $0.sourceID) == kind }
            }
        }
        for pkg in all {
            if let existing = merged[pkg.appID], rank(existing) <= rank(pkg) { continue }
            merged[pkg.appID] = pkg
        }
        setInstalled(canonicalized(merged, appID: \.appID))
        hasLoadedInstalled = true
        publishAppListToICloud()
        setUpdates(updates.filter { installed[$0.key] != nil })
        await refreshExternalApps()
    }

    /// Checks every enabled source for updates. One check runs at a time: a call while one runs makes it check
    /// once more (settings or installed apps may have changed since it started) and waits for that result.
    public func checkForUpdates(userInitiated: Bool = true) async {
        if let running = updateCheckTask {
            needsRecheck = true
            if userInitiated { recheckRefreshesInstalled = true }
            await running.value
        } else {
            // Its own task, so the waiting callers above aren't affected by this caller's cancellation.
            let check = Task { [weak self] in
                await self?.runUpdateChecks(refreshingInstalled: userInitiated)
                self?.updateCheckTask = nil
            }
            updateCheckTask = check
            await check.value
        }
        // The reason is on the Updates page (its notice); the toast only says what it means.
        if userInitiated, lastUpdateCheckFailure != nil {
            showBanner("Some updates may be missing", kind: .problem)
        }
    }

    private func runUpdateChecks(refreshingInstalled: Bool) async {
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }
        var refreshFirst = refreshingInstalled
        repeat {
            needsRecheck = false
            recheckRefreshesInstalled = false
            await checkOnce(refreshingInstalled: refreshFirst)
            refreshFirst = recheckRefreshesInstalled
        } while needsRecheck && !Task.isCancelled
    }

    /// The newer version of each manager that has one (none when offline).
    nonisolated private static func availableManagerUpdates(_ backends: [SourceKind: any PackageBackend]) async -> [SourceKind: String] {
        await withTaskGroup(of: (SourceKind, String?).self) { group in
            for (kind, backend) in backends {
                group.addTask { (kind, await backend.availableManagerUpdate()) }
            }
            var versions: [SourceKind: String] = [:]
            for await (kind, version) in group {
                if let version { versions[kind] = version }
            }
            return versions
        }
    }

    /// Resolves which installed apps have a bundle on disk, off the main actor (file system + LaunchServices).
    private func refreshOpenable() async {
        struct Probe: Sendable { let id: AppID; let path: URL?; let artifacts: [String]; let bundleID: String? }
        var probes: [Probe] = []
        for (id, pkg) in installed where pkg.kind != .formula {
            let app = snapshot.app(id)
            probes.append(Probe(id: id, path: pkg.appPath, artifacts: app?.appArtifacts ?? [],
                                bundleID: pkg.bundleIdentifier ?? app?.bundleIdentifier))
        }
        let external = externallyInstalled
        let found: [AppID: URL] = await Task.detached(priority: .utility) {
            var result: [AppID: URL] = external
            for probe in probes {
                if let path = probe.path, FileManager.default.fileExists(atPath: path.path) {
                    result[probe.id] = path
                } else if let url = LocalApps.bundleURL(artifacts: probe.artifacts, bundleID: probe.bundleID) {
                    result[probe.id] = url
                }
            }
            return result
        }.value
        openURLs = found
        let ids = Set(found.keys)
        if ids != openableApps { openableApps = ids }
        if !hasFoundAppBundles { hasFoundAppBundles = true }
    }

    /// A Mac app Homebrew still counts as installed whose app isn't on the Mac anymore: someone moved it to the Trash
    /// or elsewhere by hand. Installed leaves it out and the store says Get for it (`GetButton`). Only for packages
    /// that install an app (not a driver or a font) and once the bundles were looked for.
    public func isAppMissing(_ id: AppID) -> Bool {
        guard hasFoundAppBundles, let package = installed[id], package.kind == .cask,
              let app = app(id), !app.isCommandLine, !app.appArtifacts.isEmpty else { return false }
        return !openableApps.contains(id)
    }

    // MARK: - Opening apps

    func appURL(for id: AppID) -> URL? {
        if let cached = openURLs[id] { return cached }
        if let path = installed[id]?.appPath, FileManager.default.fileExists(atPath: path.path) { return path }
        if let url = externallyInstalled[id] { return url }
        guard let app = app(id) else { return nil }
        return LocalApps.bundleURL(artifacts: app.appArtifacts,
                                   bundleID: installed[id]?.bundleIdentifier ?? app.bundleIdentifier)
    }

    /// Cheap and observable: answered from `openableApps`, which is refreshed off the main actor.
    public func canOpen(_ id: AppID) -> Bool { openableApps.contains(id) }

    public func open(_ id: AppID) {
        guard let url = appURL(for: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            guard let error else { return }
            let message = error.brewMessage
            Task { @MainActor in self?.showBanner(message, kind: .problem) }
        }
    }

    public func revealInFinder(_ id: AppID) {
        guard let url = appURL(for: id) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
