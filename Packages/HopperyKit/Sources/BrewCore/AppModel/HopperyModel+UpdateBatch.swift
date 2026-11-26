//
//  HopperyModel+UpdateBatch.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.08.26.
//

import Foundation

// MARK: - Homebrew updates started together
//
// Homebrew updates that wait in the Homebrew lane together run as one `brew upgrade --cask a b c` (and one
// `brew upgrade --formula …`): Homebrew downloads them all in parallel, then installs them one after another
// (`PackageBackend.upgrade(_:control:)`). Each app keeps its own `BrewOperation` with its own phase, progress, log
// and result.
//
// An app's operation finishes as soon as the backend reports it done (`UpgradeControl.reportUpgraded`), so its row
// moves on while the others still install. The outcomes the backend returns after the run, read from Homebrew's JSON,
// have the last word: an app that finished early but is still outdated then ends failed after all, and its update is
// listed again.
//
// An update joins the batch of its kind that hasn't started yet, else it opens a new one at the end of the lane. So
// Update All, the menu command, the automatic pass and several Update clicks in a row run together, and a single
// Update click is a batch of one. A batch is closed once its turn comes; what's started later waits for the next one.

/// Homebrew updates of one package kind that run as one `brew upgrade`.
@MainActor
final class UpdateBatch {
    struct Member {
        let op: BrewOperation
        let token: String
        let app: CatalogApp
        let reporter: OperationReporter
    }

    let kind: PackageKind
    private(set) var members: [Member] = []
    /// Takes new members until its turn in the lane comes.
    private(set) var isOpen = true
    /// The lane task that runs it; every member's `workTask`.
    var task: Task<Void, Never>?
    /// The run that's going on, to cancel single members in it.
    private var control: UpgradeControl?
    /// Members whose cancel arrived while they were running.
    private var cancelRequested: Set<ObjectIdentifier> = []
    /// Members whose operation finished during the run, with the pending update they had then.
    private var finishedEarly: [ObjectIdentifier: EarlyFinish] = [:]

    struct EarlyFinish {
        /// Listed again if the final check says the update didn't take.
        let previousUpdate: PendingUpdate?
    }

    init(kind: PackageKind) {
        self.kind = kind
    }

    func add(_ member: Member) {
        members.append(member)
    }

    func close() {
        isOpen = false
    }

    /// Drops a member. Before the batch runs it simply leaves it; while it runs, the backend stops it when that's
    /// safe and the members still waiting continue in a new run (`UpgradeOutcome.interrupted`).
    func cancel(_ op: BrewOperation) {
        guard let member = members.first(where: { $0.op === op }) else { return }
        if op.state == .queued {
            op.finish(.cancelled)
            return
        }
        cancelRequested.insert(ObjectIdentifier(op))
        control?.cancel(member.token)
    }

    /// The members of the next run (the unfinished ones), marked running, and the control for it.
    func beginRun() -> (members: [Member], control: UpgradeControl) {
        for member in members where !member.op.isFinished && cancelRequested.contains(ObjectIdentifier(member.op)) {
            member.op.finish(.cancelled)
        }
        let running = members.filter { !$0.op.isFinished }
        let control = UpgradeControl()
        self.control = control
        for member in running where member.op.state == .queued { member.op.markRunning() }
        return (running, control)
    }

    func endRun() {
        control = nil
    }

    /// Whether `control` belongs to the run going on now (a report that arrives after the run ended is ignored).
    func isRunning(_ control: UpgradeControl) -> Bool {
        self.control === control
    }

    func noteFinishedEarly(_ op: BrewOperation, previousUpdate: PendingUpdate?) {
        finishedEarly[ObjectIdentifier(op)] = EarlyFinish(previousUpdate: previousUpdate)
    }

    func takeFinishedEarly(_ op: BrewOperation) -> EarlyFinish? {
        finishedEarly.removeValue(forKey: ObjectIdentifier(op))
    }

    func wasCancelled(_ op: BrewOperation) -> Bool {
        cancelRequested.contains(ObjectIdentifier(op))
    }
}

extension HopperyModel {
    /// Queues a Homebrew update: into the batch of its kind that hasn't started, else into a new one.
    func enqueueHomebrewUpdate(_ op: BrewOperation, token: String, kind: PackageKind, app: CatalogApp,
                               backend: any PackageBackend) {
        let batch = activeOperations.lazy.compactMap(\.updateBatch).first { $0.isOpen && $0.kind == kind }
            ?? startUpdateBatch(kind: kind, backend: backend)
        batch.add(UpdateBatch.Member(op: op, token: token, app: app, reporter: op.makeReporter()))
        op.updateBatch = batch
        op.workTask = batch.task
        op.cancelHandler = { [weak batch] op in batch?.cancel(op) }
        track(op)
    }

    private func startUpdateBatch(kind: PackageKind, backend: any PackageBackend) -> UpdateBatch {
        let batch = UpdateBatch(kind: kind)
        let previous = laneTails[.homebrew]
        let task = Task { @MainActor [weak self] in
            await previous?.value
            batch.close()
            await self?.runUpdateBatch(batch, backend: backend)
        }
        batch.task = task
        laneTails[.homebrew] = task
        return batch
    }

    /// Runs the batch until every member has its result: again with the members that didn't get their turn because
    /// another one was cancelled.
    private func runUpdateBatch(_ batch: UpdateBatch, backend: any PackageBackend) async {
        // Each run that comes back interrupted finished at least the cancelled member, so this is only a guard.
        for _ in 0...batch.members.count {
            // Nothing starts while Hoppery removes itself (HopperyModel+SelfUninstall).
            if isUninstallingHoppery {
                for member in batch.members where !member.op.isFinished { member.op.finish(.cancelled) }
                return
            }
            let (members, control) = batch.beginRun()
            guard !members.isEmpty else { return }
            let items = members.map { UpgradeItem(token: $0.token, kind: batch.kind, reporter: $0.reporter) }
            control.setUpgradedHandler { [weak self] token in
                Task { @MainActor in self?.finishEarly(token, in: batch, control: control) }
            }
            let outcomes = await backend.upgrade(items, control: control)
            control.setUpgradedHandler(nil)
            batch.endRun()

            var succeeded: [UpdateBatch.Member] = []
            var failed: [(UpdateBatch.Member, any Error)] = []
            var runsAgain = false
            for member in members {
                let outcome = outcomes[member.token] ?? .interrupted
                if let early = batch.takeFinishedEarly(member.op) {
                    // Late lines are in; the operation's log is complete.
                    member.op.drain()
                    member.op.logsAfterFinishing = false
                    if !outcome.isSucceeded { revise(member, early: early, outcome: outcome) }
                    continue
                }
                switch outcome {
                case .succeeded:
                    succeeded.append(member)
                case .failed(let error):
                    failed.append((member, error))
                case .cancelled:
                    member.op.finish(.cancelled)
                case .interrupted:
                    if batch.wasCancelled(member.op) { member.op.finish(.cancelled) } else { runsAgain = true }
                }
            }
            await finishRun(succeeded: succeeded, failed: failed)
            if !runsAgain { return }
        }
        for member in batch.members where !member.op.isFinished {
            member.op.finish(.failed("Couldn’t finish updating it. Try again."))
        }
    }

    /// The backend reported an app done while the run goes on: its operation finishes now, so its row moves to
    /// Recently Updated and Update All's count rises. The installed apps are read again once the run is over.
    private func finishEarly(_ token: String, in batch: UpdateBatch, control: UpgradeControl) {
        guard batch.isRunning(control), let member = batch.members.first(where: { $0.token == token }),
              member.op.state == .running, !member.op.isFinalizing else { return }
        member.op.drain()
        member.op.apply(.progress(1))
        member.op.logsAfterFinishing = true
        batch.noteFinishedEarly(member.op, previousUpdate: updates[member.app.id])
        markUpdated(member.app.id)
        member.op.finish(.succeeded)
    }

    /// The app's pending update goes; the running update check's result for it predates the change.
    private func markUpdated(_ id: AppID) {
        if isCheckingForUpdates { changedDuringCheck.insert(id) }
        updates[id] = nil
    }

    /// An app finished early, but the final check says it wasn't updated: it ends failed and is listed again.
    private func revise(_ member: UpdateBatch.Member, early: UpdateBatch.EarlyFinish, outcome: UpgradeOutcome) {
        if case .failed(let error) = outcome {
            member.op.reviseToFailure(error.brewMessage)
            member.op.appendTechnicalDetails(of: error)
        } else {
            member.op.reviseToFailure("Couldn’t finish updating it. Try again.")
        }
        if let update = early.previousUpdate, updates[member.app.id] == nil {
            updates[member.app.id] = update
        }
    }

    /// Results of one run. As for single operations, the apps that were updated show as finalizing while the
    /// installed apps are read again (so the button goes straight to Open), failures get their message first.
    private func finishRun(succeeded: [UpdateBatch.Member], failed: [(UpdateBatch.Member, any Error)]) async {
        for member in succeeded { member.op.beginFinalizing() }
        for (member, error) in failed {
            member.op.finish(.failed(error.brewMessage))
            member.op.appendTechnicalDetails(of: error)
            // macOS refused to replace the app (App Management): the Updates page asks for the permission now.
            if AppManagementStatus.isRefusal(error.brewMessage) { appManagement = .notAllowed }
        }
        // One refresh for the whole run, in its own task like `enqueue`'s completion.
        await Task { @MainActor in
            for member in succeeded { markUpdated(member.app.id) }
            await refreshInstalled()
        }.value
        for member in succeeded { member.op.finish(.succeeded) }
        // The manager turned out to be blocked (the status was older): detect it, so the user is asked.
        if failed.contains(where: { if case .blocked? = $0.1 as? BrewError { true } else { false } }) {
            await refreshManagerStatus()
        }
    }
}
