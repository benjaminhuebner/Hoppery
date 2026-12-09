//
//  HopperyModel+SelfUninstall.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.11.26.
//

import Foundation
import Observation

// MARK: - Uninstall Hoppery
//
// Removes Hoppery and what it set up (`SelfUninstallStep`); installed apps, Homebrew and zerobrew stay. It holds the
// maintenance lock throughout so no pass runs; a failed step stops the rest and Try Again resumes from it.

/// What the uninstall sheet shows: the steps for this Mac and how far they got (`HopperyModel.selfUninstall`).
@MainActor
@Observable
public final class SelfUninstall {
    public enum StepState: Sendable, Equatable {
        case waiting
        case running
        case done
        /// Why it failed, for the user.
        case failed(String)
    }

    public enum Phase: Sendable, Equatable {
        /// Not started yet, or the sheet was closed after a failure.
        case ready
        case running
        /// This step failed; the ones after it didn't run.
        case failed(SelfUninstallStep)
        /// Every step is done; Hoppery quits.
        case finished
    }

    /// Set by "Uninstall Hoppery…" (Settings and the app menu); Settings → Advanced shows the sheet while it's true.
    public internal(set) var isRequested = false
    /// The steps this Mac needs, in order (`SelfUninstalling.plan()`); empty until the sheet asked for them.
    public internal(set) var steps: [SelfUninstallStep] = []
    public internal(set) var phase: Phase = .ready
    /// Why the last try didn't start (Hoppery or HopperyAgent was busy).
    public internal(set) var refusal: String?
    var stepStates: [SelfUninstallStep: StepState] = [:]

    public func state(of step: SelfUninstallStep) -> StepState {
        stepStates[step] ?? .waiting
    }

    var hasFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// Removing Hoppery right now, or already done.
    var isUninstalling: Bool {
        phase == .running || phase == .finished
    }

    /// Back to the start: the next try asks for the plan again (what a failed try removed stays removed).
    func reset() {
        steps = []
        stepStates = [:]
        phase = .ready
        refusal = nil
    }
}

extension HopperyModel {
    /// Shows the uninstall sheet (Settings → Advanced, the app menu).
    public func requestSelfUninstall() {
        let state = selfUninstall
        if state.phase != .running { state.refusal = nil }
        state.isRequested = true
    }

    /// Closes the sheet (Cancel), except while the steps run. What a failed try removed stays removed.
    public func dismissSelfUninstall() {
        let state = selfUninstall
        guard state.phase != .running, state.phase != .finished else { return }
        state.isRequested = false
        state.reset()
    }

    /// Asks which steps this Mac needs, for the sheet's list.
    public func prepareSelfUninstall() async {
        let state = selfUninstall
        guard state.phase == .ready, state.steps.isEmpty else { return }
        let steps = await services.system.selfUninstaller.plan()
        if state.phase == .ready, state.steps.isEmpty { state.steps = steps }
    }

    /// Why Uninstall can't start right now (the sheet disables it meanwhile), or nil.
    public var selfUninstallWaitReason: String? {
        guard !activeOperations.isEmpty else { return nil }
        return String(
            localized: "Hoppery is still installing, updating or removing apps. You can uninstall it once they’re done.",
            bundle: #bundle)
    }

    /// Runs the uninstall's steps in order, or goes on from the one that failed. Each step's progress is in
    /// `selfUninstall`; the first failure stops the rest. Doesn't start (and says why in `selfUninstall.refusal`)
    /// while Hoppery or HopperyAgent is busy.
    public func uninstallHoppery() async {
        await uninstallHoppery(lockURL: nil)
    }

    /// - Parameter lockURL: the maintenance lock to take; by default the one Hoppery and HopperyAgent share
    ///   (none for previews and tests, as in `performScheduledMaintenance`).
    func uninstallHoppery(lockURL: URL?) async {
        let state = selfUninstall
        guard state.phase == .ready || state.hasFailed else { return }
        state.refusal = nil
        if let reason = selfUninstallWaitReason {
            state.refusal = reason
            return
        }
        // Startup ends by registering the background items again and starting the scheduler; a pass may be running.
        guard hasFinishedStartup, maintenanceTask == nil else {
            state.refusal = String(localized: "Hoppery is checking for updates. Try again in a moment.",
                                   bundle: #bundle)
            return
        }
        // HopperyAgent holds this lock for its whole run. Kept until Hoppery quits, so the agent doesn't start a
        // pass while it's being removed.
        let lockURL = lockURL ?? (persistence != nil ? MaintenanceLock.defaultURL : nil)
        let lock = lockURL.flatMap { MaintenanceLock.acquire(at: $0) }
        if lockURL != nil, lock == nil {
            state.refusal = String(localized: "Hoppery is updating apps in the background. Try again in a few minutes.",
                                   bundle: #bundle)
            return
        }
        defer { lock?.release() }

        state.phase = .running
        backgroundTask?.cancel()
        backgroundTask = nil
        // Its list in iCloud goes with it; the other Macs keep theirs.
        forgetThisMacInICloud()
        hasFinishedStartup = false

        let uninstaller = services.system.selfUninstaller
        if state.steps.isEmpty { state.steps = await uninstaller.plan() }
        for step in state.steps where state.state(of: step) != .done {
            state.stepStates[step] = .running
            do {
                try await uninstaller.perform(step)
                state.stepStates[step] = .done
            } catch {
                state.stepStates[step] = .failed(error.brewMessage)
                state.phase = .failed(step)
                // Hoppery goes on working until the user tries again (or keeps it).
                hasFinishedStartup = true
                startBackgroundLoop()
                await refreshBackgroundItems()
                return
            }
        }
        await forgetHopperyInHomebrew()
        state.phase = .finished
    }

    /// Hoppery installed from its tap stays in Homebrew's list once its app is in the Trash, and
    /// `brew upgrade --greedy` would bring it back. Only when the cask's app is gone; a failure changes nothing.
    private func forgetHopperyInHomebrew() async {
        guard let package = installed.values.first(where: { $0.sourceID == .homebrew && isHopperyItself($0.appID) }),
              package.kind == .cask, !(package.appPath.map { FileManager.default.fileExists(atPath: $0.path) } ?? false),
              let backend = services.backends[.homebrew] else { return }
        try? await backend.forgetRemovedApp(token: package.token)
    }
}
