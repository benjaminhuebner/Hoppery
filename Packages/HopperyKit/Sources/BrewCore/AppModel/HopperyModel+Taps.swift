//
//  HopperyModel+Taps.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.11.26.
//

import Foundation

// MARK: - Third-party taps
//
// Homebrew taps other than homebrew/core and homebrew/cask (`HomebrewTap`): how a developer publishes Mac apps for
// Hoppery. Outside expert mode they are "sources" and the word tap never appears. What the taps on this Mac offer
// shows up in search and Installed ("Homebrew (user/tap)" as the source), and on each tap's own page (Show Apps in
// Settings → Sources, `requestTapApps`), never on Discover, in Charts or in categories. Settings → Sources lists each
// tap under Homebrew, and Add Source… adds one (`brew tap`, then `brew trust` in the same confirmation). Taps nobody
// trusted yet are asked about when the user gets one of their apps (HopperyModel+Blockers).

extension HopperyModel {
    /// How long the tap catalog counts as fresh for a catalog refresh that may use cached data (`.preferCache`).
    static let tapCatalogMaxAge: TimeInterval = 15 * 60

    /// Reads the taps from Homebrew again: at a catalog refresh when the last read is older than `tapCatalogMaxAge`
    /// (always for `.reload`), and after Hoppery added, removed or trusted a tap. One read at a time; a call while
    /// one runs makes it read once more and waits for that. A read that fails keeps what was there.
    public func refreshTaps() async {
        needsTapRefresh = true
        if let running = tapRefreshTask {
            await running.value
            return
        }
        // Its own task, so a cancelled caller doesn't cancel the read the others wait for.
        let read = Task { [weak self] in
            while let self, self.needsTapRefresh, !Task.isCancelled {
                self.needsTapRefresh = false
                await self.readTapsOnce()
            }
            self?.tapRefreshTask = nil
        }
        tapRefreshTask = read
        await read.value
    }

    /// Starts a tap read when the last one is too old for `policy`, without waiting for it.
    func refreshTapsIfDue(_ policy: CachePolicy) {
        guard policy != .cachedOnly, tapRefreshTask == nil else { return }
        let age = tapCatalog.refreshedAt.map { Date.now.timeIntervalSince($0) } ?? .infinity
        guard policy == .reload || age > Self.tapCatalogMaxAge else { return }
        Task { [weak self] in await self?.refreshTaps() }
    }

    private func readTapsOnce() async {
        // A blocked or missing Homebrew can't answer; what was read before stays.
        guard managerStatus[.homebrew]?.isUsable == true, let backend = services.backends[.homebrew] else { return }
        let previous = tapCatalog
        guard let fresh = try? await backend.tapCatalog(previous: previous), !Task.isCancelled else { return }
        tapCatalog = fresh
        tapStore?.save(fresh)
        if !fresh.hasSameContent(as: previous) { rebuildSnapshot() }
        // This Mac's entry in iCloud names its sources: written again when they changed (it compares first).
        publishAppListToICloud()
    }

    // MARK: Lookups

    /// The third-party taps on this Mac.
    public var taps: [HomebrewTap] { tapCatalog.taps }

    /// The taps Settings → Sources lists: every one in expert mode. Otherwise the developers' sources, also one added
    /// in Terminal (its apps show up in search and Installed either way), but not Homebrew's own extra taps
    /// (`homebrew/…`), which are part of Homebrew rather than a source someone added.
    public var listedTaps: [HomebrewTap] {
        preferences.expertMode ? taps : taps.filter { !$0.isOfficial }
    }

    /// What is installed from `tap`, by name, for the message that it can't be removed yet.
    public func installedPackages(fromTap tap: String) -> [InstalledPackage] {
        installed.values.filter { $0.appID.tap == tap.lowercased() }
            .sorted { Self.sortKey(displayName(of: $0)) < Self.sortKey(displayName(of: $1)) }
    }

    /// The name of an installed package as the catalog shows it.
    public func displayName(of package: InstalledPackage) -> String {
        app(package.appID)?.name ?? TapName.shortName(package.token)
    }

    /// The source an installed package came from: "Homebrew (openai/tools)" for a package of a third-party tap, else
    /// the source's name ("Homebrew", "zerobrew").
    public func sourceName(of package: InstalledPackage) -> String {
        if sourceKind(of: package.sourceID) == .homebrew, let tap = package.appID.tap {
            return "\(sourceName(of: package.sourceID)) (\(tap))"
        }
        return sourceName(of: package.sourceID)
    }

    /// Asks the main window to show what `tap` offers (its row's Show Apps in Settings).
    public func requestTapApps(_ tap: String) {
        pageRequest = .tap(tap.lowercased())
    }

    /// The page asked for with `requestTapApps(_:)`, once.
    public func takePageRequest() -> StoreRoute? {
        defer { pageRequest = nil }
        return pageRequest
    }

    // MARK: Adding, removing, trusting

    /// Adds a tap and trusts it (`brew tap`, `brew trust`): the user confirmed both at once, after being told
    /// that nobody reviewed it. `brew tap` waits for what is queued in Homebrew's lane, since it changes what installs
    /// and updates read; a tap that is already there (tapped in Terminal) is only trusted. Afterwards the taps are
    /// read again and their apps appear.
    public func addTap(_ reference: TapReference) async throws {
        guard let backend = services.backends[.homebrew], managerStatus[.homebrew]?.isUsable == true else {
            throw BrewError.managerNotInstalled(.homebrew)
        }
        guard !TapName.isCoreOrCask(reference.name) else {
            throw BrewError.unsupported("Couldn’t add it because Homebrew’s own apps and tools are already in Hoppery.")
        }
        let isTapped = tapCatalog.tap(named: reference.name) != nil
        if !isTapped {
            try await resultInLane(.homebrew) { try await backend.addTap(reference, reporter: .discard) }.get()
        }
        do {
            try await backend.trustTap(reference.name, reporter: .discard)
        } catch {
            // Tapped but not trusted: its row says so, and its apps are listed by name until it is.
            await refreshTaps()
            throw error
        }
        await refreshTaps()
    }

    /// Removes a tap (`brew untap`), only while nothing from it is installed: Homebrew would otherwise remove those
    /// apps and tools first (`--force`) or refuse. The error names them.
    public func removeTap(_ name: String) async throws {
        let installedFromTap = installedPackages(fromTap: name)
        guard installedFromTap.isEmpty else {
            let names = installedFromTap.map(displayName(of:))
            let verb = names.count == 1 ? "comes" : "come"
            throw BrewError.unsupported("Couldn’t remove \(name) because \(names.englishList) \(verb) from it. Remove \(names.count == 1 ? "it" : "them") first.")
        }
        guard let backend = services.backends[.homebrew], managerStatus[.homebrew]?.isUsable == true else {
            throw BrewError.managerNotInstalled(.homebrew)
        }
        try await resultInLane(.homebrew) { try await backend.removeTap(name, reporter: .discard) }.get()
        // Hoppery's own source, removed by the user: it never comes back, also when it wasn't noted as added
        // (its trust had failed).
        if name.lowercased() == TapReference.hoppery.name { preferences.hasAddedHopperyTap = true }
        await refreshTaps()
    }

    // MARK: Hoppery's own source

    /// Adds and trusts Hoppery's own source (`TapReference.hoppery`) once on this Mac, without asking. Called after
    /// every look at the package managers in the app and when onboarding ends; acts only once Homebrew runs and
    /// onboarding is done. One attempt per launch; a failed one (offline) is retried silently at the next launch.
    /// Afterwards it is a source like any other (`Preferences.hasAddedHopperyTap`): once removed, it stays removed.
    func addHopperyTapIfNeeded() {
        guard !preferences.hasAddedHopperyTap, hopperyTapTask == nil, preferences.hasCompletedOnboarding,
              !isUninstallingHoppery, managerStatus[.homebrew]?.isUsable == true,
              services.backends[.homebrew] != nil else { return }
        hopperyTapTask = Task { [weak self] in await self?.addHopperyTap() }
    }

    private func addHopperyTap() async {
        let source = TapReference.hoppery
        // What Homebrew has now: the user may have added it in Terminal already.
        await refreshTaps()
        if tapCatalog.tap(named: source.name)?.isTrusted != true {
            do { try await addTap(source) } catch { return }
        }
        // Only what Homebrew lists counts: safe mode refuses to add it and only plays the trust.
        if tapCatalog.tap(named: source.name)?.isTrusted == true { preferences.hasAddedHopperyTap = true }
    }

    /// Trusts a tap the user chose to trust in Settings (`brew trust`), then reads the taps again.
    public func trustTap(_ name: String) async throws {
        guard let backend = services.backends[.homebrew] else { throw BrewError.managerNotInstalled(.homebrew) }
        try await backend.trustTap(name, reporter: .discard)
        await refreshTaps()
    }
}
