//
//  HopperyModel+Blockers.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Foundation

extension HopperyModel {
    // MARK: - Manager status

    public func refreshManagerStatus() async {
        let backends = services.backends
        let results = await withTaskGroup(of: (SourceKind, BackendStatus).self) { group in
            for (kind, backend) in backends {
                group.addTask { (kind, await backend.detect()) }
            }
            var out: [SourceKind: BackendStatus] = [:]
            for await (kind, status) in group { out[kind] = status }
            return out
        }
        // Cancelled detections report a working manager as broken ("Cancelled"); keep the last status instead.
        guard !Task.isCancelled else { return }
        var wasUnblocked = false
        for kind in [SourceKind.zerobrew, .homebrew] {
            let status = results[kind] ?? .notInstalled
            if managerStatus[kind]?.blocker != nil, status.isUsable { wasUnblocked = true }
            if managerStatus[kind] != status { managerStatus[kind] = status }
        }
        blockersChanged(wasUnblocked: wasUnblocked)
        // Homebrew may run now (found at launch, just installed, its blocker gone). Only in the app, which was
        // started: HopperyAgent's pass looks at the managers too and adds nothing.
        if startupTask != nil { addHopperyTapIfNeeded() }
    }

    // MARK: - Blocked managers
    //
    // A manager can be installed and still refuse every command: Homebrew does while Xcode's license agreement
    // isn't accepted (`BackendBlocker`). Hoppery then can't list, install or update anything from it. Instead of
    // showing Homebrew's Terminal instruction, it asks the user once (`blockerRequest`, a sheet), resolves the
    // blocker with their agreement and carries on with what they had started.

    /// What keeps an installed manager from running, if anything.
    func blocker(for kind: SourceKind) -> BackendBlocker? { managerStatus[kind]?.blocker }

    /// The first turned-on manager that is installed but blocked. Pages that can't show its apps say so.
    public var activeBlocker: BlockerRequest? {
        for kind in [SourceKind.homebrew, .zerobrew] {
            guard let blocker = blocker(for: kind),
                  source(kind.sourceID)?.isEnabled == true else { continue }
            return BlockerRequest(manager: kind, blocker: blocker)
        }
        return nil
    }

    /// Asks the user to resolve what blocks `kind`.
    public func requestBlockerResolution(_ kind: SourceKind) {
        guard blockerRequest == nil, let blocker = blocker(for: kind) else { return }
        hasOfferedBlocker = true
        blockerRequest = BlockerRequest(manager: kind, blocker: blocker)
    }

    /// The user declined. What they started while the manager was blocked doesn't run.
    public func dismissBlockerRequest() {
        guard !isResolvingBlocker else { return }
        blockerRequest = nil
        blockedActions = []
    }

    /// Resolves the blocker the user was asked about. When it is gone, the question closes, what they had
    /// started runs and the lists that couldn't load are loaded.
    /// - Returns: why it didn't work, or nil when it worked or the user cancelled the password prompt (the
    ///   question then stays open).
    public func resolveBlocker() async -> String? {
        guard let request = blockerRequest, !isResolvingBlocker,
              let backend = services.backends[request.manager] else { return nil }
        isResolvingBlocker = true
        defer { isResolvingBlocker = false }
        do {
            try await backend.resolve(request.blocker, reporter: .discard)
        } catch {
            return error.isCancellation ? nil : error.brewMessage
        }
        await refreshManagerStatus()
        guard blocker(for: request.manager) == nil else {
            switch request.blocker {
            case .xcodeLicense:
                return "Couldn’t accept the agreement. Open Xcode once, agree there, then try again."
            }
        }
        return nil
    }

    /// True when `kind` can't run now. The user is asked to resolve that, and `action` runs afterwards.
    func deferWhileBlocked(_ kind: SourceKind, _ action: @escaping @MainActor () -> Void) -> Bool {
        guard let blocker = blocker(for: kind) else { return false }
        blockedActions.append(action)
        hasOfferedBlocker = true
        if blockerRequest == nil { blockerRequest = BlockerRequest(manager: kind, blocker: blocker) }
        return true
    }

    // MARK: - Taps nobody reviewed
    //
    // Homebrew 7 won't use a third-party tap until it is trusted (`brew trust`), and Hoppery asks before Homebrew
    // installs from one, which Homebrew itself wouldn't (`HomebrewBackend.requireTrust`). Such an operation fails with
    // `TapTrust.refusal`. Instead of Homebrew's Terminal instruction, the user is asked (`trustRequest`, a sheet):
    // "<App> comes from <tap>, a source nobody reviewed. Trust it?" Trust runs `brew trust <tap>` and starts again what
    // they had started; Cancel leaves the failure, and Try Again asks once more. Automatic passes never ask.

    /// Turns operations that failed because Homebrew doesn't trust their tap into one question, for one tap at a
    /// time, and keeps what to start again once it is trusted. Runs whenever operations end (`refreshInstalled`). An
    /// install or adoption asks; an update only outside an automatic pass; a removal never (Homebrew removes packages
    /// of untrusted taps from their install receipt).
    func askAboutUntrustedTaps() {
        // The same moment takes what Homebrew's health check found after a failure, and cleans up after updates
        // (HopperyModel+Housekeeping).
        housekeepingAfterOperations()
        trustCheckedOperations.formIntersection(operations.map(\.id))
        // The manager's own question comes first; the operations are looked at once it is answered.
        guard blockerRequest == nil else { return }
        for operation in operations where operation.isFinished && !trustCheckedOperations.contains(operation.id) {
            guard let message = operation.failureMessage, let tap = TapTrust.tap(inRefusal: message),
                  let id = operation.appID else {
                trustCheckedOperations.insert(operation.id)
                continue
            }
            // Another tap is being asked about: this one waits for its turn.
            if let open = trustRequest, open.tap != tap { continue }
            trustCheckedOperations.insert(operation.id)
            guard let again = startAgain(operation, id: id) else { continue }
            trustActions.append(again)
            if trustRequest == nil {
                trustRequest = TapTrustRequest(tap: tap, appID: id, appName: operation.title)
            }
        }
    }

    /// What starts `operation` again from the same source, as Try Again would; nil for what isn't asked about.
    private func startAgain(_ operation: BrewOperation, id: AppID) -> (@MainActor () -> Void)? {
        switch operation.kind {
        case .install:
            let sourceID = operation.sourceID
            return { [weak self] in
                guard let self else { return }
                // An install from Homebrew of an app that's already in /Applications was an adoption.
                if sourceID == .homebrew, self.installState(for: id) == .installedExternally {
                    _ = self.adopt(id)
                    return
                }
                let offer = sourceID.flatMap { sourceID in self.app(id)?.offers.first { $0.sourceID == sourceID } }
                _ = self.install(id, using: offer)
            }
        case .update:
            // Updates of an automatic pass run while it runs; nothing asks on its own.
            guard maintenanceTask == nil else { return nil }
            return { [weak self] in _ = self?.update(id) }
        case .uninstall, .maintenance, .bootstrap:
            return nil
        }
    }

    /// Asks before Get (or Manage with Homebrew) starts anything for an app of a tap the tap list says isn't trusted,
    /// so no operation fails first and leaves "Couldn't install" behind the question. What was asked for starts once
    /// the tap is trusted; Cancel leaves everything as it was. The refusal from Homebrew (`askAboutUntrustedTaps`)
    /// stays the fallback for a tap list that isn't current.
    /// - Returns: true when the user is asked first and nothing was started.
    func askFirstIfUntrusted(_ id: AppID, appName: String, then action: @escaping @MainActor () -> Void) -> Bool {
        guard let tap = id.tap, let known = tapCatalog.taps.first(where: { $0.name == tap }),
              !known.trusts(id.token) else { return false }
        // One tap at a time, as for the refusals.
        if let open = trustRequest, open.tap != tap { return false }
        trustActions.append(action)
        if trustRequest == nil { trustRequest = TapTrustRequest(tap: tap, appID: id, appName: appName) }
        return true
    }

    /// Trusts the tap the user was asked about (`brew trust`; it writes their own trust list, so no password).
    /// When that worked the question closes, what they had started runs again, and the taps are read again, now with
    /// the details of its packages.
    /// - Returns: why it didn't work (the question stays open), or nil.
    public func trustRequestedTap() async -> String? {
        guard let request = trustRequest, !isTrustingTap, let backend = services.backends[.homebrew] else { return nil }
        isTrustingTap = true
        defer { isTrustingTap = false }
        do {
            try await backend.trustTap(request.tap, reporter: .discard)
        } catch {
            return error.isCancellation ? nil : error.brewMessage
        }
        trustRequest = nil
        // Trusted from now on, before the taps are read again: what starts again mustn't ask a second time.
        if let index = tapCatalog.taps.firstIndex(where: { $0.name == request.tap }) {
            tapCatalog.taps[index].isTrusted = true
        }
        let actions = trustActions
        trustActions = []
        for action in actions { action() }
        Task { [weak self] in await self?.refreshTaps() }
        // Another tap that waited is next.
        askAboutUntrustedTaps()
        return nil
    }

    /// The user declined to trust the tap. What failed keeps its failure (and its Try Again).
    public func dismissTrustRequest() {
        guard !isTrustingTap else { return }
        trustRequest = nil
        trustActions = []
        askAboutUntrustedTaps()
    }

    /// After every status refresh. A blocker that is gone (accepted here, in Xcode or in Terminal) closes its
    /// question, starts what was waiting and reloads the lists. A blocker that turned up is asked about once per
    /// launch without being prompted, because nothing from that manager works until then; during the first
    /// onboarding the Setup step asks instead.
    private func blockersChanged(wasUnblocked: Bool) {
        if let request = blockerRequest, blocker(for: request.manager) != request.blocker {
            blockerRequest = nil
            let actions = blockedActions
            blockedActions = []
            for action in actions { action() }
        }
        if wasUnblocked {
            Task { [weak self] in
                await self?.refreshInstalled()
                await self?.checkForUpdates(userInitiated: false)
            }
        }
        if !hasOfferedBlocker, blockerRequest == nil, preferences.hasCompletedOnboarding, let request = activeBlocker {
            hasOfferedBlocker = true
            blockerRequest = request
        }
    }
}
