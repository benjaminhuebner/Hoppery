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
}
