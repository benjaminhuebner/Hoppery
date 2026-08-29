//
//  HopperyModel+Operations.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.08.26.
//

import AppKit
import Foundation

extension HopperyModel {
    // MARK: - Actions

    /// While Hoppery removes itself, and after, nothing starts: the actions below return nil
    /// (HopperyModel+SelfUninstall).
    var isUninstallingHoppery: Bool { selfUninstall.isUninstalling }

    @discardableResult
    public func install(_ id: AppID, using chosenOffer: SourceOffer? = nil) -> BrewOperation? {
        guard !isUninstallingHoppery, let app = app(id) else { return nil }
        if let existing = activeOperation(for: id) { return existing }
        guard let offer = chosenOffer ?? installOffer(for: app) else {
            if let missing = missingManager(for: app) {
                let place = preferences.expertMode ? "on the Homebrew page" : "in Settings → Sources"
                showBanner("\(app.name) needs \(missing.displayName). Install it \(place).", kind: .problem)
            } else {
                showBanner(BrewError.noSourceAvailable(app.name).brewMessage, kind: .problem)
            }
            return nil
        }
        if deferWhileBlocked(offer.sourceKind, { [weak self] in _ = self?.install(id, using: chosenOffer) }) { return nil }
        if offer.sourceKind == .homebrew,
           askFirstIfUntrusted(id, appName: app.name, then: { [weak self] in _ = self?.install(id, using: chosenOffer) }) {
            return nil
        }
        guard let backend = services.backends[offer.sourceKind] else { return nil }
        let op = BrewOperation(kind: .install, title: app.name, appID: id, sourceID: offer.sourceID)
        let token = offer.token, kind = offer.kind
        enqueue(op, lane: Lane(offer.sourceKind)) { reporter in
            try await backend.install(token: token, kind: kind, reporter: reporter)
        } completion: { [weak self] op in
            await self?.afterChange(op, app: app)
        }
        return op
    }

    /// Updates everything that has an update. With `automatic`, respects per-app exclusions and
    /// skips self-updating apps unless the user opted in. Returns when all queued updates finished.
    /// Homebrew updates among them run as one `brew upgrade` per package kind (HopperyModel+UpdateBatch).
    public func updateAll(automatic: Bool = false) async {
        let candidates = automatic
            ? automaticUpdateCandidates()
            : pendingUpdates.filter { activeOperation(for: $0.appID) == nil }
        let ops = candidates.compactMap { update($0.appID) }
        await wait(for: ops)
    }

    /// The pending updates an automatic pass installs.
    func automaticUpdateCandidates() -> [PendingUpdate] {
        pendingUpdates.filter { update in
            guard activeOperation(for: update.appID) == nil else { return false }
            // A blocked manager needs an answer from the user; nothing asks on its own in the background.
            guard blocker(for: sourceKind(of: update.sourceID)) == nil else { return false }
            // Nothing from a source the user turned off changes on its own.
            guard source(update.sourceID)?.isEnabled == true else { return false }
            guard preferences.isAutoUpdateEnabled(for: update.appID) else { return false }
            if update.isSelfUpdating && !preferences.includeSelfUpdatingApps { return false }
            if update.requiresApproval { return false }
            // Homebrew's `sudo` would put up a password prompt nobody asked for (HopperyAgent can't show one, so
            // there it would fail every hour). Such updates wait for the user unless Hoppery's helper answers it.
            if update.needsAdministrator && !helperAnswersSudo { return false }
            // Like the App Store: never quit an app the user is working in. It updates on a later pass.
            return !isRunning(update.appID)
        }
    }

    /// Whether Hoppery's helper gives Homebrew's `sudo` the password, so steps that need administrator rights run
    /// without a prompt. The same as `PrivilegedAccess.answersSudoWithHelper`, which the model configures from these
    /// two (`refreshPrivilegedAccess`), but observable and per model.
    public var helperAnswersSudo: Bool {
        preferences.adminAccess == .helper && helperHasPassword == true
    }

    /// - Parameters:
    ///   - removeData: also remove support files declared by the package (Homebrew `--zap`).
    ///   - leftovers: additional scanned items the user selected; moved to the Trash afterwards.
    @discardableResult
    public func uninstall(_ id: AppID, removeData: Bool, leftovers: [LeftoverItem] = []) -> BrewOperation? {
        guard !isUninstallingHoppery else { return nil }
        if let existing = activeOperation(for: id) { return existing }
        let leftoverService = services.leftovers

        if let pkg = installed[id], let app = app(id) {
            let kind = sourceKind(of: pkg.sourceID)
            if deferWhileBlocked(kind, { [weak self] in
                _ = self?.uninstall(id, removeData: removeData, leftovers: leftovers)
            }) { return nil }
            guard let backend = services.backends[kind] else { return nil }
            let op = BrewOperation(kind: .uninstall, title: app.name, appID: id, sourceID: pkg.sourceID)
            let token = pkg.token, pkgKind = pkg.kind, bundleID = pkg.bundleIdentifier ?? app.bundleIdentifier
            enqueue(op, lane: Lane(kind)) { reporter in
                try await backend.uninstall(token: token, kind: pkgKind, removeData: removeData, reporter: reporter)
                try await Self.trashLeftovers(leftovers, service: leftoverService, bundleIdentifier: bundleID,
                                              appName: app.name, reporter: reporter)
            } completion: { [weak self] op in
                await self?.afterChange(op, app: app)
            }
            return op
        }

        // Not managed by a source: move the bundle (and selected leftovers) to the Trash.
        if let url = externallyInstalled[id], let app = app(id) {
            let op = BrewOperation(kind: .uninstall, title: app.name, appID: id, sourceID: nil)
            let items = [LeftoverItem(url: url, kind: .other)] + leftovers
            enqueue(op, lane: .files) { reporter in
                reporter.phase("Moving to Trash")
                try await leftoverService.moveToTrash(items, bundleIdentifier: app.bundleIdentifier, appName: app.name,
                                                      reporter: reporter)
            } completion: { [weak self] op in
                await self?.afterChange(op, app: app)
            }
            return op
        }
        return nil
    }

    /// Lets Homebrew manage an app that was installed by hand (`brew install --cask --adopt`).
    @discardableResult
    public func adopt(_ id: AppID) -> BrewOperation? {
        guard !isUninstallingHoppery, let app = app(id), app.kind == .cask, let backend = services.backends[.homebrew],
              managerStatus[.homebrew]?.isInstalled == true else { return nil }
        if let existing = activeOperation(for: id) { return existing }
        if deferWhileBlocked(.homebrew, { [weak self] in _ = self?.adopt(id) }) { return nil }
        if askFirstIfUntrusted(id, appName: app.name, then: { [weak self] in _ = self?.adopt(id) }) { return nil }
        let op = BrewOperation(kind: .install, title: app.name, appID: id, sourceID: .homebrew)
        let token = app.token
        enqueue(op, lane: .homebrew) { reporter in
            try await backend.adopt(token: token, kind: .cask, reporter: reporter)
        } completion: { [weak self] _ in
            await self?.refreshInstalled()
        }
        return op
    }

    /// Installs a package manager (onboarding, Settings).
    @discardableResult
    public func installManager(_ kind: SourceKind) -> BrewOperation? {
        guard !isUninstallingHoppery, let backend = services.backends[kind] else { return nil }
        if let existing = operations.last(where: { $0.kind == .bootstrap && $0.sourceID == kind.sourceID && !$0.isFinished }) {
            return existing
        }
        let op = BrewOperation(kind: .bootstrap, title: kind.displayName, appID: nil, sourceID: kind.sourceID)
        enqueue(op, lane: Lane(kind)) { reporter in
            try await backend.installManager(reporter: reporter)
        } completion: { [weak self] _ in
            guard let self else { return }
            await self.refreshManagerStatus()
            self.rebuildSnapshot()
            await self.refreshInstalled()
        }
        return op
    }

    public func cancel(_ op: BrewOperation) { op.cancel() }

    public func clearFinishedOperations() {
        operations.removeAll { $0.isFinished }
    }

    public func wait(for ops: [BrewOperation]) async {
        for op in ops { await op.workTask?.value }
    }

    // MARK: - Uninstall choices

    /// Finds the app's data (read-only) and sorts it by what its package lists for removal.
    public func scanLeftovers(for app: CatalogApp) async -> AppDataScan {
        let bundleID = installed[app.id]?.bundleIdentifier ?? app.bundleIdentifier
        let items = await services.leftovers.scan(bundleIdentifier: bundleID, appName: app.name,
                                                  declaredPaths: app.declaredLeftovers)
        let declared = declaredLeftovers(for: app).classify(items)
        return AppDataScan(items: items, owned: declared.owned, unclear: declared.unclear)
    }

    /// Removed like a command line tool: no app data, no scan.
    public func uninstallsAsCommandLineTool(_ app: CatalogApp) -> Bool {
        app.isCommandLine || installedPackage(for: app.id)?.kind == .formula
    }

    /// Whether removing `app` with its data also runs the package manager's own cleanup
    /// (`LeftoverItem.usesPackageCleanup`). Yes while `scan` is nil (not done yet); Uninstall waits for it.
    public func usesPackageCleanup(for app: CatalogApp, removingData: Bool, scan: AppDataScan?,
                                   selection: Set<LeftoverItem.ID>) -> Bool {
        guard removingData, !uninstallsAsCommandLineTool(app), installedPackage(for: app.id) != nil else { return false }
        guard let scan else { return true }
        return LeftoverItem.usesPackageCleanup(found: scan.items, listedByPackage: scan.owned, selection: selection)
    }

    /// What uninstalling an installed package does, in one sentence; expert mode names the package manager.
    public func removalSentence(for app: CatalogApp, installed package: InstalledPackage) -> String {
        // Drivers and plug-ins (BlackHole, a font) aren't in Applications.
        let place = !uninstallsAsCommandLineTool(app) && (package.appPath != nil || canOpen(app.id))
            ? "your Applications folder" : "your Mac"
        return preferences.expertMode
            ? "\(sourceName(of: package.sourceID)) removes \(app.name) from \(place)."
            : "\(app.name) will be removed from \(place)."
    }

    // MARK: - Detail extras

    /// The command an action would run, for expert mode.
    public func commandPreview(_ action: PackageAction, for id: AppID) -> String? {
        guard let app = app(id) else { return nil }
        let offer: SourceOffer?
        if action == .install || action == .adopt {
            offer = effectiveOffer(for: app)
        } else if let pkg = installed[id] {
            offer = SourceOffer(sourceID: pkg.sourceID, sourceKind: sourceKind(of: pkg.sourceID), sourceName: "",
                                token: pkg.token, kind: pkg.kind, version: nil)
        } else {
            offer = nil
        }
        guard let offer, let backend = services.backends[offer.sourceKind] else { return nil }
        return backend.commandPreview(action, token: offer.token, kind: offer.kind)
    }

    // MARK: - Internals

    /// A serial queue of operations. Each package manager has its own, because Homebrew and zerobrew hold global
    /// locks; moving files to the Trash has one too.
    enum Lane {
        case homebrew, zerobrew, files

        /// The lane of the source kind's own commands.
        init(_ kind: SourceKind) {
            switch kind {
            case .homebrew: self = .homebrew
            case .zerobrew: self = .zerobrew
            }
        }
    }

    /// Runs `work` after what waits in `lane` and holds the lane until it's done, without an operation, so nothing
    /// shows in the main window (housekeeping, `brew tap`).
    func inLane<T: Sendable>(_ lane: Lane, _ work: @escaping @MainActor () async -> T) async -> T {
        let previous = laneTails[lane]
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        laneTails[lane] = Task { _ = await task.value }
        return await task.value
    }

    /// `inLane` for work that throws; the lane is held until it ends either way.
    func resultInLane<T: Sendable>(_ lane: Lane, _ work: @escaping @MainActor () async throws -> T) async
        -> Result<T, any Error> {
        await inLane(lane) { @MainActor () async -> Result<T, any Error> in
            do {
                return .success(try await work())
            } catch {
                return .failure(error)
            }
        }
    }

    /// Moves the leftovers the user selected to the Trash, once the app itself is gone. Dismissing the password
    /// prompt for some of them skips those: the uninstall succeeded, and the output says what stayed. Cancelling the
    /// operation still ends it as cancelled.
    private static func trashLeftovers(_ items: [LeftoverItem], service: any LeftoverService, bundleIdentifier: String?,
                                       appName: String, reporter: OperationReporter) async throws {
        let existing = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !existing.isEmpty else { return }
        reporter.phase("Removing app data")
        do {
            try await service.moveToTrash(existing, bundleIdentifier: bundleIdentifier, appName: appName, reporter: reporter)
        } catch where (error as? BrewError) == .userCancelled && !Task.isCancelled {
            let stayed = existing.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            reporter.info("Skipped: the administrator prompt for the selected app data was cancelled"
                + (stayed.isEmpty ? "." : ". Not moved to the Trash:"))
            for item in stayed { reporter.info(item.url.path) }
        }
    }

    /// Whether the app is currently running (matched by bundle id or bundle location).
    private func isRunning(_ id: AppID) -> Bool {
        let bundleID = installed[id]?.bundleIdentifier ?? app(id)?.bundleIdentifier
        let path = installed[id]?.appPath?.standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.contains { running in
            if let bundleID, running.bundleIdentifier == bundleID { return true }
            if let path, running.bundleURL?.standardizedFileURL.path == path { return true }
            return false
        }
    }
}
