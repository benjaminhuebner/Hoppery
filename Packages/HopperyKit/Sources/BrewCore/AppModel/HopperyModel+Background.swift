//
//  HopperyModel+Background.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Foundation

// MARK: - Background items (updater, helper) and administrator rights
//
// Two parts of Hoppery run without the app:
// - HopperyAgent (`BackgroundItem.updater`): registered while automatic updates are on. It wakes every hour and runs
//   the scheduled maintenance when it's due and Hoppery isn't open (`runBackgroundPass`).
// - HopperyHelper (`BackgroundItem.helper`): registered while the user chose "Don't ask" for administrator
//   rights. macOS asks them to allow it once in System Settings; Hoppery then asks for their password once and the
//   helper keeps it for Homebrew's `sudo`.
// Nothing is registered before onboarding is done, except the helper when the user sets it up there.

extension HopperyModel {
    /// Brings macOS's registrations in line with the settings, then reads their state.
    public func syncBackgroundItems() async {
        if preferences.hasCompletedOnboarding {
            await setRegistered(.updater, preferences.autoUpdateApps || preferences.updatesManagersAutomatically)
            await setRegistered(.helper, preferences.adminAccess == .helper)
        }
        await refreshBackgroundItems()
    }

    /// Registers the helper now (onboarding's Setup step), so the user can allow it before they finish.
    public func registerHelper() async {
        await setRegistered(.helper, true)
        await refreshBackgroundItems()
    }

    /// Reads the items' state from macOS and asks the helper whether it keeps a password. Call when Hoppery
    /// becomes active again: the user may have allowed the helper in System Settings meanwhile.
    public func refreshBackgroundItems() async {
        var statuses: [BackgroundItem: BackgroundItemStatus] = [:]
        for item in BackgroundItem.allCases { statuses[item] = services.system.status(of: item) }
        if backgroundItems != statuses { backgroundItems = statuses }
        // Ask the helper itself: a running helper is what counts, and HopperyAgent can't read the registration
        // (`SMAppService` answers for the app only). Without a helper the request fails right away.
        let hasPassword = try? await PrivilegedHelper.send(.status).hasPassword ?? false
        if helperHasPassword != hasPassword { helperHasPassword = hasPassword }
        refreshPrivilegedAccess()
    }

    /// The user's choice and the helper's state, for `AdminRunner` and Homebrew's `sudo`.
    func refreshPrivilegedAccess() {
        PrivilegedAccess.configure(mode: preferences.adminAccess,
                                   helperIsRunning: helperHasPassword != nil,
                                   helperHasPassword: helperHasPassword == true)
    }

    /// Gives the helper the account password once. It checks the password against the account (which must be an
    /// administrator) and keeps it in the Mac's System keychain, for Homebrew's `sudo` (`PasswordVault`).
    /// - Throws: the helper's message, e.g. when the password is wrong.
    public func storeAdminPassword(_ password: String) async throws {
        _ = try await PrivilegedHelper.send(.storePassword(password))
        helperHasPassword = true
        refreshPrivilegedAccess()
    }

    /// Switches how Hoppery gets administrator rights.
    /// - Touch ID: Hoppery adds its `pam_tid.so` line to `/etc/pam.d/sudo_local` (macOS asks for the password once).
    /// - Any other choice removes that line again (a line the user added stays): with it, `sudo` would show the
    ///   Touch ID prompt before Hoppery's helper could answer.
    /// - Leaving "Don't ask": the helper forgets the password, then it's unregistered.
    public func setAdminAccess(_ mode: AdminAccess) async throws {
        let previous = preferences.adminAccess
        guard mode != previous else { return }
        if mode == .touchID, !TouchIDSudo.isEnabled {
            try await AdminRunner.run(TouchIDSudo.enableScript,
                                      prompt: "Hoppery wants to let you use Touch ID for administrator rights.")
        } else if mode != .touchID, TouchIDSudo.isEnabledByHoppery {
            try await AdminRunner.run(TouchIDSudo.disableScript,
                                      prompt: "Hoppery wants to turn off Touch ID for administrator rights.")
        }
        if previous == .helper, helperHasPassword != nil {
            _ = try? await PrivilegedHelper.send(.forgetPassword)
        }
        preferences.adminAccess = mode
        await syncBackgroundItems()
    }

    public func openLoginItemsSettings() {
        services.system.openLoginItemsSettings()
    }

    private func setRegistered(_ item: BackgroundItem, _ registered: Bool) async {
        let system = services.system
        switch (system.status(of: item), registered) {
        case (.unavailable, _), (.enabled, true), (.requiresApproval, true), (.notRegistered, false):
            return
        case (.notRegistered, true):
            do {
                try system.register(item)
            } catch {
                // `.requiresApproval` comes back as an error on some systems; the status below tells the truth.
                if system.status(of: item) == .notRegistered {
                    let what = item == .helper ? "the helper" : "automatic updates"
                    showBanner("Couldn’t set up \(what). \(error.localizedDescription)", kind: .problem)
                }
            }
        case (_, false):
            try? await system.unregister(item)
        }
    }

    // MARK: - HopperyAgent

    /// One run of HopperyAgent while Hoppery is closed: the scheduled maintenance (package managers, update check,
    /// automatic updates, housekeeping) when it's due, exactly as the app runs it, with nothing that could show a
    /// password dialog. The updates it made appear under Recently Updated the next time Hoppery opens, its cleanup
    /// in Settings and what its health check found on the Updates page (`housekeeping.json`).
    public func runBackgroundPass() async {
        PrivilegedAccess.setInteractive(false)
        guard preferences.hasCompletedOnboarding, preferences.autoUpdateApps || preferences.updatesManagersAutomatically,
              isMaintenanceDue else { return }
        // What the app did last (housekeeping.json): the pass's cleanup and health check follow the same schedule.
        loadHousekeeping()
        await refreshBackgroundItems()
        async let proxy: Void = SystemProxy.prepare()
        async let status: Void = refreshManagerStatus()
        _ = await (proxy, status)
        await refreshCatalog(policy: .preferCache)
        await refreshInstalled()

        let before = Set(operations.map(\.id))
        await performScheduledMaintenance(refreshingInstalled: false)
        let updated = operations.filter { !before.contains($0.id) && $0.kind == .update && $0.state == .succeeded }
        let records = updated.compactMap { op -> BackgroundUpdateRecord? in
            guard let id = op.appID else { return nil }
            return BackgroundUpdateRecord(appID: id, name: op.title, version: installed[id]?.installedVersion,
                                          date: op.finishedAt ?? .now)
        }
        BackgroundUpdateLog.append(records)
    }

    /// What a pass would do right now, without doing it (`HopperyAgent --check`): whether it's due, and the updates
    /// it would install.
    public func backgroundPassPreview() async -> [String] {
        var lines = [
            "Onboarding done: \(preferences.hasCompletedOnboarding)",
            "Automatic updates: apps \(preferences.autoUpdateApps), Homebrew \(preferences.updatesAutomatically(.homebrew)), zerobrew \(preferences.updatesAutomatically(.zerobrew))",
            "Due: \(isMaintenanceDue) (last check \(preferences.lastUpdateCheck.map { "\($0)" } ?? "never"), schedule \(preferences.updateFrequency.title))",
        ]
        await refreshBackgroundItems()
        lines.append("Signed by a team: \(HopperyCode.teamIdentifier != nil), main bundle: \(Bundle.main.bundlePath)")
        lines.append("Administrator rights: \(preferences.adminAccess.rawValue), helper \(backgroundItems[.helper].map { "\($0)" } ?? "?"), password kept \(helperHasPassword.map { "\($0)" } ?? "unknown")")
        await refreshManagerStatus()
        await refreshCatalog(policy: .preferCache)
        await refreshInstalled()
        // The check stamps its time; put it back, so trying this out doesn't move the schedule.
        let lastCheck = preferences.lastUpdateCheck
        await checkForUpdates(userInitiated: false)
        preferences.lastUpdateCheck = lastCheck
        let candidates = automaticUpdateCandidates()
        lines.append("Updates found: \(pendingUpdates.count), installed automatically: \(candidates.count)")
        lines += candidates.map { "  \(app($0.appID)?.name ?? $0.token) \($0.availableVersion ?? "")" }
        // Housekeeping: when the pass would clean up and check Homebrew, and what a cleanup would free (dry runs).
        loadHousekeeping()
        let record = housekeeping.record
        lines.append("Cleanup: last \(record.lastCleanup.map { "\($0.date), freed \($0.freedBytes.map(String.init) ?? "?") bytes" } ?? "never"), due \(isCleanupDue), managers \(housekeepingManagers.map(\.kind.displayName).joined(separator: ", "))")
        lines.append("Health check: last \(record.lastHealthCheck.map { "\($0)" } ?? "never"), due \(isHealthCheckDue), notices \(record.notices.map(\.rawValue).joined(separator: ", "))")
        await refreshStorageEstimate()
        lines.append("A cleanup would free: \(housekeeping.reclaimableBytes.map { "\($0) bytes" } ?? "unknown"), unneeded dependencies: \(housekeeping.unneededDependencies.joined(separator: ", "))")
        return lines
    }

    /// Reads what HopperyAgent updated while Hoppery was closed.
    func loadBackgroundUpdates() {
        let records = BackgroundUpdateLog.load(since: .now.addingTimeInterval(-7 * 86_400))
        if backgroundUpdates != records { backgroundUpdates = records }
    }
}
