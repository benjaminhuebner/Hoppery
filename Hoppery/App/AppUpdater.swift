//
//  AppUpdater.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

import BrewCore
import Foundation
import Observation
import Sparkle

/// Hoppery's own updates through Sparkle, the only type that uses it. The feed, its key and the defaults (checks on,
/// updates installed automatically) are in Info.plist.
@Observable
final class AppUpdater: SelfUpdater {
    private(set) var canCheckForUpdates = false
    private(set) var lastUpdateCheck: Date?

    // Written through only when a person changes it, never when Sparkle's own value is copied in.
    var installsUpdatesAutomatically = false {
        didSet {
            guard !isSyncing else { return }
            let updater = controller.updater
            guard installsUpdatesAutomatically != updater.automaticallyDownloadsUpdates else { return }
            // Sparkle ignores automatic downloads while its scheduled checks are off.
            if installsUpdatesAutomatically { updater.automaticallyChecksForUpdates = true }
            updater.automaticallyDownloadsUpdates = installsUpdatesAutomatically
        }
    }

    @ObservationIgnored private let delegate: Delegate
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var isSyncing = false

    init(model: HopperyModel) {
        delegate = Delegate(model: model)
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: delegate,
                                                  userDriverDelegate: nil)
        let updater = controller.updater
        delegate.cycleFinished = { [weak self] in self?.syncFromSparkle() }
        syncFromSparkle()
        // Sparkle may report these from another thread; only the Sendable new value crosses to the main actor.
        observations.append(updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in self?.canCheckForUpdates = value }
        })
        for setting in [\SPUUpdater.automaticallyChecksForUpdates, \.automaticallyDownloadsUpdates] {
            observations.append(updater.observe(setting) { [weak self] _, _ in
                Task { @MainActor in self?.syncFromSparkle() }
            })
        }
    }

    /// Starts the scheduled checks. Calling it again does nothing.
    func start() {
        controller.startUpdater()
    }

    func checkForUpdates() {
        controller.updater.checkForUpdates()
    }

    private func syncFromSparkle() {
        let updater = controller.updater
        canCheckForUpdates = updater.canCheckForUpdates
        lastUpdateCheck = updater.lastUpdateCheckDate
        let automatic = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
        guard installsUpdatesAutomatically != automatic else { return }
        isSyncing = true
        installsUpdatesAutomatically = automatic
        isSyncing = false
    }

    /// Sparkle's delegate, an `NSObject` made before the controller, which keeps only a weak reference to it.
    private final class Delegate: NSObject, SPUUpdaterDelegate {
        private weak var model: HopperyModel?
        var cycleFinished: (() -> Void)?

        init(model: HopperyModel) {
            self.model = model
        }

        func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
            cycleFinished?()
        }

        /// "Install and Relaunch" waits for running installs, updates and removals instead of stopping them.
        func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                     untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
            guard let model, !model.activeOperations.isEmpty else { return false }
            Task { @MainActor [weak model] in
                while let model, !model.activeOperations.isEmpty {
                    try? await Task.sleep(for: .seconds(1))
                }
                installHandler()
            }
            return true
        }
    }
}
