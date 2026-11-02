//
//  HopperyModel+Housekeeping.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Foundation
import Observation

// MARK: - Housekeeping
//
// People who don't know Homebrew never clean up after it, so Hoppery does, and keeps Homebrew in working order,
// without asking and without anything in the main window. Settings → Advanced → Storage says what happened and has
// Clean Up Now; the Updates page shows a notice only for what can't be done without the user (`HomebrewNotice`).
// In expert mode the console shows every command.
//
// When it runs (all of it never while Hoppery removes itself, never for a manager that is blocked, missing or turned
// off in Sources, and each manager's commands in that manager's lane, after what waits there):
// - Cleanup (`brew cleanup`, `zb gc`: old versions and downloads, never an installed package): in the scheduled
//   maintenance pass of the app and HopperyAgent when the last one is a week old, and after a round of updates
//   (the pass's automatic updates, Update All, single updates) once no update runs any more. A person who told
//   Homebrew not to clean up by itself (`HOMEBREW_NO_INSTALL_CLEANUP`) keeps that; Clean Up Now still cleans.
// - Dependencies nothing needs: removed by themselves only right after Hoppery removed the package that needed them
//   (`HomebrewBackend.removeOrphanedDependencies`). Others, perhaps left by something removed in Terminal and perhaps
//   used there, are only listed in Settings and removed when the user chooses to (`removeUnneededDependencies`).
// - Health check (`brew doctor`): in the maintenance pass once a day, before the update check, and by the backend
//   itself when a command failed in a way Hoppery doesn't understand (then it runs the command once more if it
//   repaired something). Repairs come from an allowlist (`HomebrewDoctor`); those that need administrator rights run
//   through the helper, or wait for the user's "Repair…".
//
// `housekeeping.json` in Application Support keeps the dates and notices, so the app shows what HopperyAgent did.

/// The state Settings → Advanced → Storage and the Updates page's notice show (`HopperyModel.housekeeping`).
@MainActor
@Observable
public final class Housekeeping {
    /// The last cleanup, the last health check and its notices (kept in `housekeeping.json`).
    public internal(set) var record = HousekeepingRecord()
    /// How many bytes a cleanup would free now (Homebrew's dry run); nil until asked, or when it can't tell.
    public internal(set) var reclaimableBytes: Int64?
    /// Command line tools installed only for others and needed by nothing now (Homebrew's autoremove dry run).
    public internal(set) var unneededDependencies: [String] = []
    public internal(set) var isCleaningUp = false
    public internal(set) var isRemovingDependencies = false
    public internal(set) var isEstimating = false
    public internal(set) var isResolvingNotice = false
    /// The Homebrew page's Check Now is running `brew doctor`.
    public internal(set) var isCheckingHealth = false
    /// Why the last Clean Up Now or removal didn't work, for Settings.
    public internal(set) var failure: String?

    /// Where `record` is kept; nil for previews and tests that keep nothing on disk.
    @ObservationIgnored var storeURL: URL?
    /// False once a read-only report was shown (safe mode): from then on this run writes nothing, so the real app never
    /// takes a check that repaired nothing, or a made-up notice, for its own.
    @ObservationIgnored var writesRecord = true
    /// Waits for a round of updates to end, then cleans up.
    @ObservationIgnored var cleanupAfterUpdatesTask: Task<Void, Never>?

    func save() {
        if writesRecord, let storeURL { record.save(to: storeURL) }
    }
}

extension HopperyModel {
    /// About once a week, as Homebrew's own full cleanup runs every 30 days on install (`HOMEBREW_CLEANUP_PERIODIC_FULL_DAYS`)
    /// but people who only use Hoppery update apps far more often than they install new ones.
    static let cleanupInterval: TimeInterval = 7 * 86_400
    /// About once a day; 20 hours, so a daily schedule that runs a little early still checks.
    static let healthCheckInterval: TimeInterval = 20 * 3600

    /// Reads `housekeeping.json` (at launch, and in HopperyAgent before its pass).
    /// - Parameter url: where it's kept; by default Application Support, none for previews and tests.
    func loadHousekeeping(from url: URL? = nil) {
        let state = housekeeping
        state.storeURL = url ?? (persistence != nil ? HousekeepingRecord.defaultURL : nil)
        if let storeURL = state.storeURL { state.record = HousekeepingRecord.load(from: storeURL) }
    }

    var isCleanupDue: Bool {
        let last = housekeeping.record.lastCleanupAttempt ?? housekeeping.record.lastCleanup?.date ?? .distantPast
        return last.addingTimeInterval(Self.cleanupInterval) <= .now
    }

    var isHealthCheckDue: Bool {
        (housekeeping.record.lastHealthCheck ?? .distantPast).addingTimeInterval(Self.healthCheckInterval) <= .now
    }

    /// The managers housekeeping may touch: installed and able to run (not blocked), their source turned on.
    var housekeepingManagers: [(kind: SourceKind, backend: any PackageBackend)] {
        [SourceKind.homebrew, .zerobrew].compactMap { kind in
            guard managerStatus[kind]?.isUsable == true, source(kind.sourceID)?.isEnabled == true,
                  let backend = services.backends[kind] else { return nil }
            return (kind, backend)
        }
    }

    /// Whether a manager is there to clean up after (Settings disables Clean Up Now otherwise).
    public var canCleanUp: Bool { !housekeepingManagers.isEmpty }

    // MARK: - In the maintenance pass

    /// The daily health check, before the pass looks for updates, so a repaired Homebrew can install them.
    func runScheduledHealthCheck() async {
        guard !isUninstallingHoppery, preferences.checksHealthDaily, isHealthCheckDue,
              let homebrew = housekeepingManagers.first(where: { $0.kind == .homebrew })?.backend else { return }
        let report = await inLane(.homebrew) {
            await homebrew.checkHealth(HealthCheckRequest(trigger: .scheduled), reporter: .console)
        }
        // No report (an older Homebrew without `doctor --json`, or safe mode): tried again on the next pass.
        if let report { applyHealthReport(report) }
    }

    /// The Homebrew page's Check Now (expert mode): `brew doctor` at once, its report taken like the daily one's.
    public func checkHealthNow() async {
        let state = housekeeping
        guard !state.isCheckingHealth, !isUninstallingHoppery,
              let homebrew = housekeepingManagers.first(where: { $0.kind == .homebrew })?.backend else { return }
        state.isCheckingHealth = true
        defer { state.isCheckingHealth = false }
        let report = await inLane(.homebrew) {
            await homebrew.checkHealth(HealthCheckRequest(trigger: .requested), reporter: .console)
        }
        if let report { applyHealthReport(report) }
    }

    /// The pass's cleanup: when the last one is a week old, or when the pass updated something.
    func runScheduledCleanup(afterUpdates: Bool) async {
        guard !isUninstallingHoppery, preferences.cleansUpAutomatically, afterUpdates || isCleanupDue else { return }
        await cleanUp(automatic: true)
    }

    // MARK: - After operations

    /// Every time operations end (`askAboutUntrustedTaps`, from `refreshInstalled`): takes the report of a health
    /// check a backend ran after a failure, and once a round of updates is over, cleans up after it.
    func housekeepingAfterOperations() {
        for kind in [SourceKind.homebrew, .zerobrew] {
            if let report = services.backends[kind]?.takeHealthReport() { applyHealthReport(report) }
        }
        scheduleCleanupAfterUpdates()
    }

    /// Updates since the last cleanup, finished or still running, from Homebrew or zerobrew.
    private func hasManagerUpdates(since date: Date, includingRunning: Bool) -> Bool {
        operations.contains { operation in
            guard operation.kind == .update, operation.sourceID != nil else { return false }
            if includingRunning, !operation.isFinished { return true }
            return operation.state == .succeeded && (operation.finishedAt ?? .now) > date
        }
    }

    private func scheduleCleanupAfterUpdates() {
        let state = housekeeping
        // The pass cleans up after its own updates; before onboarding nothing runs by itself.
        guard state.cleanupAfterUpdatesTask == nil, maintenanceTask == nil, preferences.hasCompletedOnboarding,
              !isUninstallingHoppery else { return }
        let since = state.record.lastCleanup?.date ?? .distantPast
        guard hasManagerUpdates(since: since, includingRunning: true) else { return }
        state.cleanupAfterUpdatesTask = Task { [weak self] in
            // Until the round is over: Update All's apps finish one after another.
            while let self, !Task.isCancelled, self.activeOperations.contains(where: { $0.kind == .update }) {
                try? await Task.sleep(for: .seconds(3))
            }
            guard let self else { return }
            defer { self.housekeeping.cleanupAfterUpdatesTask = nil }
            guard !Task.isCancelled, self.maintenanceTask == nil,
                  self.hasManagerUpdates(since: since, includingRunning: false),
                  // A cleanup since (the pass's, or Clean Up Now) already covered it.
                  (self.housekeeping.record.lastCleanup?.date ?? .distantPast) <= since else { return }
            await self.cleanUp(automatic: true)
        }
    }

    // MARK: - Cleanup

    /// Cleans up with every manager housekeeping may touch, one after another in their lanes, and records what was
    /// freed. Returns whether any manager ran.
    @discardableResult
    func cleanUp(automatic: Bool) async -> Bool {
        let state = housekeeping
        guard !isUninstallingHoppery, !state.isCleaningUp else { return false }
        state.isCleaningUp = true
        defer { state.isCleaningUp = false }
        var total: CleanupResult?
        var failures: [String] = []
        var ran = false
        for (kind, backend) in housekeepingManagers {
            let outcome = await resultInLane(Lane(kind)) {
                try await backend.cleanUp(automatic: automatic, reporter: .console)
            }
            switch outcome {
            case .success(let result?):
                ran = true
                total = total.map { $0 + result } ?? result
            case .success(nil):
                ran = true
            case .failure(let error):
                failures.append("\(kind.displayName): \(error.brewMessage)")
            }
        }
        // A cleanup that failed (or that safe mode refused) is tried again on the next pass, as a failed package manager
        // update is; one that ran or was turned off waits a week.
        if ran { state.record.lastCleanupAttempt = .now }
        if let total {
            state.record.lastCleanup = CleanupRecord(date: .now, freedBytes: total.freedBytes, automatic: automatic)
            let freed = total.freedBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "an unknown amount"
            CommandJournal.note("Hoppery cleaned up: \(freed) freed.")
        }
        // "Not cleaned up: Homebrew: Couldn’t finish …": the failure already starts with "Couldn’t".
        for failure in failures { CommandJournal.note("Not cleaned up: \(failure)") }
        if ran { state.save() }
        if !automatic { state.failure = failures.isEmpty ? nil : failures.joined(separator: "\n") }
        return total != nil
    }

    /// Clean Up Now (Settings → Advanced → Storage): cleans up, then looks again at what's left.
    public func cleanUpNow() async {
        housekeeping.failure = nil
        await cleanUp(automatic: false)
        await refreshStorageEstimate()
    }

    /// What a cleanup would free now and which dependencies nothing needs, for Settings. Read-only and quick
    /// (Homebrew's dry runs, about a second).
    public func refreshStorageEstimate() async {
        let state = housekeeping
        guard !state.isEstimating, !isUninstallingHoppery else { return }
        state.isEstimating = true
        defer { state.isEstimating = false }
        var bytes: Int64?
        var dependencies: [String] = []
        for (kind, backend) in housekeepingManagers {
            if let estimate = await backend.cleanupEstimate() { bytes = (bytes ?? 0) + estimate }
            // Removing them goes to Homebrew (`removeUnneededDependencies`); zerobrew has no such list.
            if kind == .homebrew { dependencies = (try? await backend.unneededDependencies()) ?? [] }
        }
        state.reclaimableBytes = bytes
        state.unneededDependencies = dependencies
    }

    /// Removes the dependencies nothing needs that Settings listed, after the user chose to (only those still
    /// unneeded right now go; see `PackageBackend.removeDependencies`).
    public func removeUnneededDependencies() async {
        let state = housekeeping
        let names = state.unneededDependencies
        guard !names.isEmpty, !state.isRemovingDependencies, !isUninstallingHoppery,
              let homebrew = housekeepingManagers.first(where: { $0.kind == .homebrew })?.backend else { return }
        state.isRemovingDependencies = true
        defer { state.isRemovingDependencies = false }
        state.failure = nil
        let outcome = await resultInLane(.homebrew) {
            try await homebrew.removeDependencies(names, reporter: .console)
        }
        if case .failure(let error) = outcome, !error.isCancellation { state.failure = error.brewMessage }
        await refreshInstalled()
        await refreshStorageEstimate()
    }

    // MARK: - Health notices

    /// The notice the Updates page shows, if any: the first by priority that the user didn't close, while Homebrew
    /// is installed, turned on and not waiting for something else the user has to answer (the blocker's notice
    /// comes first).
    public var visibleHomebrewNotice: HomebrewNotice? {
        guard managerStatus[.homebrew]?.isInstalled == true, source(SourceID.homebrew)?.isEnabled == true,
              activeBlocker == nil else { return nil }
        let record = housekeeping.record
        return record.notices.first { !record.dismissedNotices.contains($0) }
    }

    /// Takes a health check's report: its notices replace the old ones, and what it repaired goes to the console.
    func applyHealthReport(_ report: HealthReport) {
        let state = housekeeping
        if report.isReadOnly { state.writesRecord = false }
        state.record.lastHealthCheck = max(state.record.lastHealthCheck ?? .distantPast, report.checkedAt)
        state.record.notices = report.notices
        // A closed notice whose finding went away may come back later as new.
        state.record.dismissedNotices.removeAll { !report.notices.contains($0) }
        for repaired in report.repaired { CommandJournal.note("Hoppery repaired Homebrew: \(repaired).") }
        state.save()
    }

    /// The notice's button: "Repair…" (asks for the password when there's no helper) or "Install…" (Apple's
    /// installer for the command line tools).
    /// - Returns: why it didn't work, or nil.
    public func resolveHomebrewNotice() async -> String? {
        let state = housekeeping
        guard let notice = visibleHomebrewNotice, notice.hasAction, !state.isResolvingNotice,
              let homebrew = services.backends[.homebrew] else { return nil }
        state.isResolvingNotice = true
        defer { state.isResolvingNotice = false }
        let outcome = await resultInLane(.homebrew) {
            try await homebrew.resolveNotice(notice, reporter: .console)
        }
        switch outcome {
        case .success(let report?):
            applyHealthReport(report)
            if report.notices.contains(notice) {
                return report.failed.first ?? (report.repairedSomething ? nil : "Couldn’t repair Homebrew. Try again later.")
            }
            await refreshInstalled()
            return nil
        case .success(nil):
            return nil
        case .failure(let error):
            return error.isCancellation ? nil : error.brewMessage
        }
    }

    /// Closes a notice without an action (an old Mac, an old Xcode); it stays closed while that finding stays.
    public func dismissHomebrewNotice() {
        guard let notice = visibleHomebrewNotice, !notice.hasAction else { return }
        housekeeping.record.dismissedNotices.append(notice)
        housekeeping.save()
    }

    // MARK: - Previews

    /// A model whose housekeeping shows a cleanup three days ago, what's left to free, and a notice.
    public static func previewHousekeeping(notice: HomebrewNotice? = nil) -> HopperyModel {
        let model = HopperyModel.preview()
        let state = model.housekeeping
        state.record = HousekeepingRecord(
            lastCleanup: CleanupRecord(date: .now.addingTimeInterval(-3 * 86_400), freedBytes: 1_240_000_000, automatic: true),
            lastHealthCheck: .now, notices: notice.map { [$0] } ?? [])
        state.reclaimableBytes = 666_600_000
        state.unneededDependencies = ["libyaml", "oniguruma"]
        return model
    }
}
