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
            showBanner(String(localized: "Some updates may be missing", bundle: #bundle), kind: .problem)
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

    private func checkOnce(refreshingInstalled: Bool) async {
        changedDuringCheck = []
        if refreshingInstalled { await refreshInstalled() }

        let includeSelfUpdating = preferences.includeSelfUpdatingApps
        // Sources the user turned off aren't queried (no `brew outdated`).
        let backends = services.backends.filter {
            managerStatus[$0.key]?.isUsable == true && source($0.key.sourceID)?.isEnabled == true
        }
        let names = Dictionary(uniqueKeysWithValues: backends.keys.map { ($0, sourceName(of: $0.sourceID)) })

        // The managers' own new versions, asked alongside their packages.
        async let newManagerVersions = Self.availableManagerUpdates(backends)

        var failures: [String] = []
        var failed: Set<SourceKind> = []
        var cancelled = false
        let results = await withTaskGroup(of: (SourceKind, Result<[PendingUpdate], Error>).self) { group in
            for (kind, backend) in backends {
                group.addTask {
                    do { return (kind, .success(try await backend.outdatedPackages(includeSelfUpdating: includeSelfUpdating))) }
                    catch { return (kind, .failure(error)) }
                }
            }
            var out: [PendingUpdate] = []
            for await (kind, result) in group {
                switch result {
                case .success(let list):
                    out += list
                case .failure(let error):
                    if error.isCancellation { cancelled = true; continue }
                    failed.insert(kind)
                    failures.append("\(names[kind] ?? kind.rawValue): \(error.brewMessage)")
                }
            }
            return out
        }
        // A cancelled check proves nothing: keep the previous results and timestamp.
        if cancelled || Task.isCancelled { return }

        // Keep the previous entries of a source whose query failed (same rule as refreshInstalled), so a broken
        // tap or an offline moment doesn't make its updates disappear.
        var map = updates.filter { failed.contains(sourceKind(of: $0.value.sourceID)) }
        for update in results where installed[update.appID]?.sourceID == update.sourceID || installed[update.appID] == nil {
            map[update.appID] = update
        }
        var fresh = canonicalized(map, appID: \.appID)
        // Results for apps installed, updated or removed while the check ran predate that change.
        for id in changedDuringCheck { fresh.removeValue(forKey: id) }
        setUpdates(fresh)
        let managerVersions = await newManagerVersions
        if managerUpdates != managerVersions { managerUpdates = managerVersions }
        lastUpdateCheckFailure = failures.isEmpty ? nil : failures.joined(separator: " · ")
        // Stamped even after a failure; otherwise the scheduler would retry a broken source every minute.
        preferences.lastUpdateCheck = .now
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

    // MARK: - Apps on disk

    func refreshExternalApps() async {
        let found = await Task.detached(priority: .utility) { LocalApps.scan() }.value
        let external = Self.externalApps(found: found, artifactIndex: artifactIndex, installed: installed)
        if external != externallyInstalled { externallyInstalled = external }
        await refreshOpenable()
    }

    /// The bundles in `found` (`LocalApps.scan`) that match a cask nothing installed, leaving out a bundle at the
    /// path an installed package manages (another cask of the same app).
    nonisolated static func externalApps(found: [String: URL], artifactIndex: [String: AppID],
                                         installed: [AppID: InstalledPackage]) -> [AppID: URL] {
        var external: [AppID: URL] = [:]
        let managedPaths = Set(installed.values.compactMap { $0.appPath?.standardizedFileURL.path })
        for (name, url) in found {
            guard let id = artifactIndex[name], installed[id] == nil,
                  !managedPaths.contains(url.standardizedFileURL.path) else { continue }
            external[id] = url
        }
        return external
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

    /// The offer Get installs `app` from right now: for an app whose bundle is gone (`isAppMissing`), the source that
    /// still lists it, so it comes back from where it was installed (Homebrew then runs `brew reinstall --cask`,
    /// `HomebrewBackend.installArguments`); else the first source that can install it.
    public func installOffer(for app: CatalogApp) -> SourceOffer? {
        if isAppMissing(app.id), let package = installed[app.id] { return offer(for: package) }
        return effectiveOffer(for: app)
    }

    /// The catalog's offer for an installed package's source, or one made from the package when the catalog has none.
    private func offer(for package: InstalledPackage) -> SourceOffer {
        app(package.appID)?.offers.first { $0.sourceID == package.sourceID }
            ?? SourceOffer(sourceID: package.sourceID, sourceKind: sourceKind(of: package.sourceID),
                           sourceName: sourceName(of: package.sourceID), token: package.token, kind: package.kind,
                           version: nil)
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
