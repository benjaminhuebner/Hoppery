//
//  HopperyModel+Lifecycle.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.10.26.
//

import Foundation

extension HopperyModel {
    // MARK: - Lifecycle

    /// Call at launch. Shows cached data immediately, then refreshes everything. Runs once, in its own task:
    /// a cancelled caller (e.g. the window's `.task` when the window closes) doesn't cancel startup, and
    /// later calls wait for the same run.
    public func start() async {
        if startupTask == nil {
            startupTask = Task { [weak self] in await self?.runStartup() }
        }
        await startupTask?.value
    }

    private func runStartup() async {
        loadHousekeeping()
        if let cached = try? await services.catalog.loadSnapshot(buildInput(), policy: .cachedOnly), !cached.isEmpty {
            snapshot = cached
            catalogPhase = .loaded
        }

        // The system proxy (a PAC file is read once) before Homebrew goes online for the installed apps.
        async let proxy: Void = SystemProxy.prepare()
        async let status: Void = refreshManagerStatus()
        _ = await (proxy, status)

        await refreshCatalog(policy: .preferCache)
        await refreshInstalled()
        startCloudLists()
        loadBackgroundUpdates()
        await syncBackgroundItems()

        if isMaintenanceDue && preferences.hasCompletedOnboarding {
            // Installed packages were refreshed just now.
            if await !performScheduledMaintenance(refreshingInstalled: false) {
                // HopperyAgent is running its pass (it started before Hoppery opened). Show what's waiting
                // meanwhile without moving the schedule: the scheduler runs Hoppery's own pass once the agent
                // is done.
                let lastCheck = preferences.lastUpdateCheck
                await checkForUpdates(userInitiated: false)
                preferences.lastUpdateCheck = lastCheck
            }
        } else {
            await checkForUpdates(userInitiated: false)
        }
        hasFinishedStartup = true
        startBackgroundLoop()
    }

    /// When scheduled maintenance should run next: one update interval after the last check.
    private var nextMaintenanceDate: Date {
        (preferences.lastUpdateCheck ?? .distantPast).addingTimeInterval(preferences.updateFrequency.interval)
    }

    var isMaintenanceDue: Bool { nextMaintenanceDate <= .now }

    /// Call after the Mac wakes from sleep or the app becomes active again.
    public func resumeIfDue() async {
        // Before startup finished, managers and installed apps aren't known yet; startup runs maintenance itself.
        guard hasFinishedStartup, preferences.hasCompletedOnboarding, isMaintenanceDue else { return }
        await performScheduledMaintenance()
    }

    /// Call when Hoppery comes to the front: reads the installed apps again, so what the user installed or
    /// removed in Terminal meanwhile shows without a relaunch. At most once in `minimumAge`, never before startup
    /// finished or while Hoppery removes itself, and not while Hoppery works on apps (every operation that ends reads
    /// them anyway). Only reads; the update schedule stays as it is.
    public func refreshInstalledAfterActivation(minimumAge: TimeInterval = 60) async {
        guard hasFinishedStartup, preferences.hasCompletedOnboarding, activeOperations.isEmpty,
              installedRefreshesRunning == 0 else { return }
        if let last = installedRefreshedAt, Date.now.timeIntervalSince(last) < minimumAge { return }
        await refreshInstalled()
    }

    /// Restarts the scheduler, e.g. after the update frequency changed.
    public func startBackgroundLoop() {
        backgroundTask?.cancel()
        backgroundTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wait = max(60, self.nextMaintenanceDate.timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                // The sleep clock keeps counting while the Mac sleeps; wake or activation may have run it already.
                guard self.isMaintenanceDue else { continue }
                await self.performScheduledMaintenance()
            }
        }
    }

    /// Updates package managers (daily), refreshes the catalog and the installed apps, checks for updates and
    /// installs them when automatic updates are on. One pass at a time: a call while a pass runs waits for it, and
    /// none starts while HopperyAgent runs one (`MaintenanceLock`).
    /// - Parameters:
    ///   - refreshingInstalled: false when the caller refreshed the installed apps just before.
    ///   - lockURL: the maintenance lock to take; by default the one Hoppery and HopperyAgent share. Previews and
    ///     tests (models that keep nothing in Application Support) share none by default.
    /// - Returns: false when no pass ran: before onboarding, while Hoppery removes itself, or while the other process
    ///   holds the lock. The schedule stays due then, so the scheduler tries again on its next tick.
    @discardableResult
    func performScheduledMaintenance(refreshingInstalled: Bool = true, lockURL: URL? = nil) async -> Bool {
        guard preferences.hasCompletedOnboarding, !isUninstallingHoppery else { return false }
        if let running = maintenanceTask {
            await running.value
            return true
        }
        let lockURL = lockURL ?? (persistence != nil ? MaintenanceLock.defaultURL : nil)
        let lock = lockURL.flatMap { MaintenanceLock.acquire(at: $0) }
        if lockURL != nil, lock == nil { return false }
        // Its own task, so restarting the scheduler (`startBackgroundLoop`) doesn't cancel a pass halfway
        // through `brew update` or an upgrade.
        let pass = Task { [weak self] in
            await self?.runMaintenancePass(refreshingInstalled: refreshingInstalled)
            lock?.release()
            self?.maintenanceTask = nil
        }
        maintenanceTask = pass
        await pass.value
        return true
    }

    private func runMaintenancePass(refreshingInstalled: Bool) async {
        // Each package manager on its own schedule: its switch (expert mode; always on outside it) and its own date.
        let dueManagers = [SourceKind.zerobrew, .homebrew].filter { kind in
            preferences.updatesAutomatically(kind)
                && (preferences.lastUpdate(of: kind) ?? .distantPast) < Date.now.addingTimeInterval(-20 * 3600)
        }
        if !dueManagers.isEmpty {
            await wait(for: updateManagers(only: Set(dueManagers)))
        }
        // Pick up installs, upgrades and removals done outside Hoppery (e.g. `brew install` in Terminal).
        if refreshingInstalled { await refreshInstalled() }
        await refreshCatalog(policy: .preferCache)
        // Housekeeping runs whatever the update settings say (HopperyModel+Housekeeping): a daily look at Homebrew
        // before the updates, so a repaired Homebrew can install them, and a cleanup after them.
        await runScheduledHealthCheck()
        await checkForUpdates(userInitiated: false)
        let before = Set(operations.map(\.id))
        if preferences.autoUpdateApps, !Task.isCancelled {
            await updateAll(automatic: true)
        }
        let updated = operations.contains { operation in
            !before.contains(operation.id) && operation.kind == .update && operation.state == .succeeded
                && operation.sourceID != nil
        }
        if !Task.isCancelled { await runScheduledCleanup(afterUpdates: updated) }
    }

    // MARK: - Onboarding

    /// Shows onboarding again (Window → Welcome to Hoppery) without pausing updates.
    public func requestOnboarding() {
        isOnboardingRequested = true
    }

    public func completeOnboarding() {
        isOnboardingRequested = false
        preferences.hasCompletedOnboarding = true
        preferences.onboardingResumeStep = nil
        preferences.onboardingResumePlan = []
        // Count the first check from now: the user just chose their update settings.
        preferences.lastUpdateCheck = .now
        rebuildSnapshot()
        // A first run ends here: Homebrew is set up, and Hoppery's own source joins it.
        addHopperyTapIfNeeded()
        Task {
            await syncBackgroundItems()
            await refreshInstalled()
            await checkForUpdates(userInitiated: false)
        }
    }
}
