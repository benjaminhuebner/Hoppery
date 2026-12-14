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
                let manager = missing.displayName
                showBanner(preferences.expertMode
                           ? String(localized: "\(app.name) needs \(manager). Install it on the Homebrew page.",
                                    bundle: #bundle, comment: "1: an app, 2: Homebrew or zerobrew.")
                           : String(localized: "\(app.name) needs \(manager). Install it in Settings → Sources.",
                                    bundle: #bundle, comment: "1: an app, 2: Homebrew or zerobrew."),
                           kind: .problem)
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

    @discardableResult
    public func update(_ id: AppID) -> BrewOperation? {
        guard !isUninstallingHoppery, !isHopperyItself(id), let pkg = installed[id], let app = app(id) else { return nil }
        if let existing = activeOperation(for: id) { return existing }
        let kind = sourceKind(of: pkg.sourceID)
        if deferWhileBlocked(kind, { [weak self] in _ = self?.update(id) }) { return nil }
        guard let backend = services.backends[kind] else { return nil }
        let op = BrewOperation(kind: .update, title: app.name, appID: id, sourceID: pkg.sourceID)

        switch kind {
        case .homebrew:
            // Runs in one `brew upgrade` with the Homebrew updates started together (HopperyModel+UpdateBatch).
            enqueueHomebrewUpdate(op, token: pkg.token, kind: pkg.kind, app: app, backend: backend)
        case .zerobrew:
            let token = pkg.token, pkgKind = pkg.kind
            enqueue(op, lane: Lane(kind)) { reporter in
                try await backend.upgrade(token: token, kind: pkgKind, reporter: reporter)
            } completion: { [weak self] op in
                await self?.afterChange(op, app: app)
            }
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
        if isHopperyItself(id) {
            requestSelfUninstall()
            return nil
        }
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
                reporter.phase(String(localized: "Moving to the Trash", bundle: #bundle, comment: "Status of an app."))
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

    /// Updates installed package managers (`brew update`, zerobrew self-update + index refresh), whether or not
    /// they have a new version: `brew update` also brings third-party taps up to date.
    /// Skips managers whose source is turned off; `updateManager(_:)` still updates one on request. `only` limits it
    /// to the kinds that are due (the maintenance pass).
    @discardableResult
    public func updateManagers(only kinds: Set<SourceKind>? = nil) -> [BrewOperation] {
        [SourceKind.zerobrew, .homebrew]
            .filter { kinds?.contains($0) ?? true }
            // A blocked manager can't update, and this runs on its own: it doesn't ask.
            .filter { source($0.sourceID)?.isEnabled == true && blocker(for: $0) == nil }
            .compactMap { updateManager($0) }
    }

    /// Updates one package manager. Returns the running operation if one is already in progress.
    @discardableResult
    public func updateManager(_ kind: SourceKind) -> BrewOperation? {
        guard !isUninstallingHoppery, managerStatus[kind]?.isInstalled == true,
              let backend = services.backends[kind] else { return nil }
        if let running = operations.last(where: { $0.kind == .maintenance && $0.sourceID == kind.sourceID && !$0.isFinished }) {
            return running
        }
        if deferWhileBlocked(kind, { [weak self] in _ = self?.updateManager(kind) }) { return nil }
        let op = BrewOperation(kind: .maintenance, title: kind.displayName, appID: nil, sourceID: kind.sourceID)
        enqueue(op, lane: Lane(kind)) { reporter in
            try await backend.updateManager(reporter: reporter)
        } completion: { [weak self] op in
            guard let self else { return }
            if op.isFinalizing {
                self.preferences.recordUpdate(of: kind)
                self.managerUpdates[kind] = nil
            }
            await self.refreshManagerStatus()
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
        // Looking into a container is what makes macOS ask about other apps' data: keep the answer it got.
        if items.contains(where: { $0.kind == .containers || $0.kind == .groupContainers }) {
            await refreshAppDataAccess(askIfNeeded: true)
        }
        let declared = declaredLeftovers(for: app).classify(items)
        return AppDataScan(items: items, owned: declared.owned, unclear: declared.unclear)
    }

    /// Removed like a command line tool: no app data, no scan.
    public func uninstallsAsCommandLineTool(_ app: CatalogApp) -> Bool {
        app.isCommandLine || installedPackage(for: app.id)?.kind == .formula
    }

    /// Only something Hoppery manages, or an app it found in Applications, can be uninstalled.
    public func canUninstall(_ id: AppID) -> Bool {
        installedPackage(for: id) != nil || installState(for: id) == .installedExternally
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
        let inApplications = !uninstallsAsCommandLineTool(app) && (package.appPath != nil || canOpen(app.id))
        let source = sourceName(of: package.sourceID), name = app.name
        return switch (preferences.expertMode, inApplications) {
        case (true, true):
            String(localized: "\(source) removes \(name) from your Applications folder.", bundle: #bundle,
                   comment: "1: Homebrew or zerobrew, 2: an app.")
        case (true, false):
            String(localized: "\(source) removes \(name) from your Mac.", bundle: #bundle,
                   comment: "1: Homebrew or zerobrew, 2: an app or command line tool.")
        case (false, true):
            String(localized: "\(name) will be removed from your Applications folder.", bundle: #bundle)
        case (false, false):
            String(localized: "\(name) will be removed from your Mac.", bundle: #bundle)
        }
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

    private func enqueue(
        _ op: BrewOperation,
        lane: Lane,
        work: @escaping @Sendable (OperationReporter) async throws -> Void,
        completion: @escaping @MainActor (BrewOperation) async -> Void
    ) {
        let previous = laneTails[lane]
        let reporter = op.makeReporter()
        // The completion refreshes installed/manager state. It runs outside the operation's task so Cancel doesn't
        // reach those queries (cancelled brew/zb queries would leave stale state). Unstructured tasks don't inherit
        // cancellation; awaiting it keeps lane order and `wait(for:)` intact.
        let complete: @MainActor () async -> Void = {
            await Task { @MainActor in await completion(op) }.value
        }
        let task = Task { @MainActor [weak self] in
            await previous?.value
            if Task.isCancelled || op.isFinished {
                op.finish(.cancelled)
                return
            }
            op.markRunning()
            do {
                // Work that returns without throwing made its change, even if Cancel arrived at the very end.
                try await work(reporter)
                op.beginFinalizing()
                await complete()
                op.finish(.succeeded)
            } catch {
                if error.isCancellation || Task.isCancelled {
                    op.finish(.cancelled)
                } else {
                    op.finish(.failed(error.brewMessage))
                    op.appendTechnicalDetails(of: error)
                }
                await complete()
                // The manager turned out to be blocked (the status was older): detect it, so the user is asked.
                if case .blocked? = error as? BrewError { await self?.refreshManagerStatus() }
            }
        }
        laneTails[lane] = task
        op.workTask = task
        track(op)
    }

    /// Lists a new operation as active until it finishes.
    func track(_ op: BrewOperation) {
        operations.append(op)
        activeOperations.append(op)
        if let appID = op.appID { activeByApp[appID] = op }
        op.onFinish = { [weak self] finished in self?.operationFinished(finished) }
        if operations.count > 300 {
            let finished = operations.prefix(operations.count - 300).filter(\.isFinished).map(\.id)
            operations.removeAll { finished.contains($0.id) }
        }
    }

    private func operationFinished(_ op: BrewOperation) {
        activeOperations.removeAll { $0 === op }
        if let appID = op.appID, activeByApp[appID] === op { activeByApp[appID] = nil }
    }

    private func afterChange(_ op: BrewOperation, app: CatalogApp) async {
        guard op.isFinalizing else {
            // macOS refused to change the app (App Management): the Updates page asks for the permission now.
            if let message = op.failureMessage, AppManagementStatus.isRefusal(message) {
                appManagement = .notAllowed
            }
            // Failed or cancelled part way: show what's really there (a failed `brew install` can still leave
            // the app installed).
            await refreshInstalled()
            return
        }
        // The running update check's results for this app predate the change.
        if isCheckingForUpdates { changedDuringCheck.insert(app.id) }
        if op.kind == .update { updates[app.id] = nil }
        await refreshInstalled()
    }

    /// Moves the leftovers the user selected to the Trash, once the app itself is gone. Dismissing the password
    /// prompt for some of them skips those: the uninstall succeeded, and the output says what stayed. Cancelling the
    /// operation still ends it as cancelled.
    private static func trashLeftovers(_ items: [LeftoverItem], service: any LeftoverService, bundleIdentifier: String?,
                                       appName: String, reporter: OperationReporter) async throws {
        let existing = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !existing.isEmpty else { return }
        reporter.phase(String(localized: "Removing app data", bundle: #bundle, comment: "Status of an app."))
        do {
            try await service.moveToTrash(existing, bundleIdentifier: bundleIdentifier, appName: appName, reporter: reporter)
        } catch where (error as? BrewError) == .userCancelled && !Task.isCancelled {
            let stayed = existing.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            reporter.info(stayed.isEmpty
                ? String(localized: "The administrator prompt was cancelled, so the selected app data wasn’t moved to the Trash.",
                         bundle: #bundle)
                : String(
                    localized: "The administrator prompt was cancelled, so these items weren’t moved to the Trash:",
                    bundle: #bundle, comment: "Followed by lines with the items’ paths."))
            for item in stayed { reporter.info(item.url.path) }
        }
    }

    /// Whether the app is currently running (matched by bundle id or bundle location).
    private func isRunning(_ id: AppID) -> Bool {
        let bundleID = installed[id]?.bundleIdentifier ?? app(id)?.bundleIdentifier
        let path = installed[id]?.appPath?.standardizedFileURL.path
        return isAppRunning(bundleID, path)
    }

    static func isRunningOnThisMac(bundleIdentifier bundleID: String?, path: String?) -> Bool {
        NSWorkspace.shared.runningApplications.contains { running in
            if let bundleID, running.bundleIdentifier == bundleID { return true }
            if let path, running.bundleURL?.standardizedFileURL.path == path { return true }
            return false
        }
    }
}
