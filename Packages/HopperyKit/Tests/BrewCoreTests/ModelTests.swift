//
//  ModelTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.08.26.
//

import Foundation
import Testing
@testable import BrewCore

@MainActor
@Suite struct ModelTests {
    @Test func installStateReflectsInstalledAndUpdates() {
        let model = HopperyModel.preview()
        #expect(model.installState(for: .cask("iterm2")) == .updateAvailable(installed: "3.6.4", available: "3.6.6"))
        #expect(model.installState(for: .cask("rectangle")) == .installed(version: "0.92"))
        #expect(model.installState(for: .cask("raycast")) == .notInstalled)
    }

    @Test func effectiveOfferPrefersHigherPrioritySource() throws {
        let model = HopperyModel.preview(expertMode: true)
        let jq = try #require(model.app(.formula("jq")))
        #expect(model.effectiveOffer(for: jq)?.sourceID == .zerobrew)
        model.managerStatus[.zerobrew] = .notInstalled
        #expect(model.effectiveOffer(for: jq)?.sourceID == .homebrew)
    }

    @Test func installRunsThroughLaneAndFinishes() async throws {
        let model = HopperyModel.preview()
        let op = try #require(model.install(.cask("raycast")))
        #expect(model.installState(for: .cask("raycast")).isBusy)
        // A second request for the same app returns the running operation.
        #expect(model.install(.cask("raycast")) === op)
        await model.wait(for: [op])
        #expect(op.state == .succeeded)
        #expect(op.progress == 1)
        #expect(op.log.contains { $0.text.contains("successfully installed") })
    }

    @Test func operationsInOneLaneRunSerially() async throws {
        let model = HopperyModel.preview()
        let first = try #require(model.install(.cask("raycast")))
        let second = try #require(model.install(.cask("obsidian")))
        try await Task.sleep(for: .milliseconds(300))
        #expect(first.state == .running)
        #expect(second.state == .queued)
        second.cancel()
        #expect(second.state == .cancelled)
        await model.wait(for: [first, second])
        #expect(first.state == .succeeded)
        #expect(second.state == .cancelled)
    }

    @Test func movingSourcesChangesPriority() {
        let model = HopperyModel.preview()
        #expect(model.sources.map(\.id) == [.zerobrew, .homebrew])
        model.moveSource(.homebrew, by: -1)
        #expect(model.sources.map(\.id) == [.homebrew, .zerobrew])
        model.moveSource(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        #expect(model.sources.map(\.id) == [.zerobrew, .homebrew])
    }

    @Test func maintenanceNeverRunsBeforeOnboarding() async {
        let model = HopperyModel.preview(onboarded: false)
        model.preferences.autoUpdateApps = true
        await model.performScheduledMaintenance()
        #expect(model.operations.isEmpty)
    }

    /// What was installed or removed in Terminal shows when Hoppery comes to the front.
    @Test func comingToTheFrontReadsTheInstalledAppsAgainButNotAllTheTime() async {
        let reads = CallCounter()
        let model = HopperyModel.previewReplacing(backends: [
            .homebrew: ScriptedBackend(kind: .homebrew, installedCalls: reads),
            .zerobrew: ScriptedBackend(kind: .zerobrew),
        ])
        await model.refreshManagerStatus()

        await model.refreshInstalledAfterActivation()
        #expect(reads.count == 0, "not before the start is through")

        model.hasFinishedStartup = true
        await model.refreshInstalledAfterActivation()
        #expect(reads.count == 1)
        await model.refreshInstalledAfterActivation()
        #expect(reads.count == 1, "read a moment ago: not again within a minute")
        await model.refreshInstalledAfterActivation(minimumAge: 0)
        #expect(reads.count == 2)

        model.previewStartInstall(.cask("ghostty"))
        await model.refreshInstalledAfterActivation(minimumAge: 0)
        #expect(reads.count == 2, "an operation that runs reads them itself when it ends")
    }

    @Test func pendingUpdatesHideCommandLineToolsAndDependencies() {
        let model = HopperyModel.preview()
        // jq (a formula) has an update but command line tools are hidden.
        #expect(!model.pendingUpdates.contains { $0.appID == .formula("jq") })
        model.preferences.expertMode = true
        #expect(model.pendingUpdates.contains { $0.appID == .formula("jq") })
        model.installed[.formula("jq")]?.isDependency = true
        #expect(!model.pendingUpdates.contains { $0.appID == .formula("jq") })
    }

    @Test("An app moved to the Trash by hand counts as not installed, has no update, and comes back with Get")
    func appsMovedToTheTrashAreNotInstalled() throws {
        let model = HopperyModel.preview()
        model.hasFoundAppBundles = true
        let iterm = AppID.cask("iterm2")
        let source = try #require(model.installedPackage(for: iterm)?.sourceID)
        #expect(model.pendingUpdates.contains { $0.appID == iterm })
        #expect(model.installedApps.contains { $0.id == iterm })
        #expect(!model.isAppMissing(iterm))

        // Homebrew still lists iTerm2, but its app is gone from the Mac.
        model.openableApps.remove(iterm)
        #expect(model.isAppMissing(iterm))
        #expect(model.installState(for: iterm) == .notInstalled)
        #expect(model.installedPackage(for: iterm) == nil)
        #expect(!model.installedApps.contains { $0.id == iterm })
        #expect(!model.pendingUpdates.contains { $0.appID == iterm })
        // So neither Update All nor an automatic pass touches it.
        model.preferences.autoUpdateApps = true
        #expect(!model.automaticUpdateCandidates().contains { $0.appID == iterm })
        // It isn't on this Mac's list for the other Macs, and it explains no recommendation.
        #expect(!model.exportedAppList().entries.contains(.cask("iterm2")))
        #expect(!model.recommendationBasis.chosen.contains(iterm))
        // Another Mac's list offers it for installing instead of calling it installed.
        let plan = model.appListPlan(AppList(taps: [], entries: [.cask("iterm2")]))
        #expect(plan.first?.status != .installed)

        // Get puts it back from the source that still lists it.
        let operation = try #require(model.install(iterm))
        #expect(operation.kind == .install)
        #expect(operation.sourceID == source)

        // Found again: installed, with its update.
        model.openableApps.insert(iterm)
        #expect(model.installedPackage(for: iterm) != nil)
        #expect(model.pendingUpdates.contains { $0.appID == iterm })
    }

    @Test func updatesNeedingAdministratorRightsWaitUnlessTheHelperAnswers() async throws {
        let model = HopperyModel.preview()
        // An installer-package cask, not running (no bundle to match).
        let id = AppID.cask("example-pkg")
        model.installed[id] = InstalledPackage(appID: id, sourceID: .homebrew, token: "example-pkg", kind: .cask,
                                               installedVersion: "1.0")
        model.updates[id] = PendingUpdate(appID: id, sourceID: .homebrew, token: "example-pkg", kind: .cask,
                                          installedVersion: "1.0", availableVersion: "2.0", needsAdministrator: true)
        func isAutomatic() -> Bool { model.automaticUpdateCandidates().contains { $0.appID == id } }

        for mode in [AdminAccess.password, .touchID] {
            model.preferences.adminAccess = mode
            #expect(!isAutomatic(), "\(mode) would ask")
        }
        model.preferences.adminAccess = .helper
        model.helperHasPassword = nil
        #expect(!isAutomatic(), "the helper doesn't answer")
        model.helperHasPassword = false
        #expect(!isAutomatic(), "the helper keeps no password, so sudo would ask")
        model.helperHasPassword = true
        #expect(isAutomatic())

        // The user can always start it.
        model.preferences.adminAccess = .password
        let op = try #require(model.update(id))
        await model.wait(for: [op])
        #expect(op.state == .succeeded)
    }

    @Test func pinningCategoriesKeepsOrder() {
        let prefs = Preferences.inMemory()
        #expect(prefs.pinnedCategories == Preferences.defaultPinnedCategories)
        // Any number can be pinned: a seventh goes to the end, once.
        prefs.setPinned(.games, true)
        #expect(prefs.isPinned(.games))
        #expect(prefs.pinnedCategories.last == .games)
        prefs.setPinned(.games, true)
        #expect(prefs.pinnedCategories.count == Preferences.defaultPinnedCategories.count + 1)

        prefs.setPinned(.utilities, false)
        #expect(!prefs.isPinned(.utilities))
    }

    @Test func turnedOffSourceIsNotUpdatedAutomatically() async {
        let model = HopperyModel.preview(expertMode: true)
        model.setSource(.zerobrew, enabled: false)
        await model.updateAll(automatic: true)
        #expect(!model.operations.contains { $0.sourceID == .zerobrew })
        // Homebrew is on, so its updates run.
        #expect(model.operations.contains { $0.sourceID == .homebrew && $0.state == .succeeded })
    }

    /// Homebrew is the package manager for Mac apps: it can't be turned off. zerobrew starts off and can be.
    @Test func homebrewIsRequiredAndZerobrewStartsOff() {
        let model = HopperyModel(services: .preview, preferences: .inMemory(), persistsSources: false)
        #expect(model.source(.homebrew)?.isEnabled == true)
        #expect(model.source(.zerobrew)?.isEnabled == false)
        model.setSource(.homebrew, enabled: false)
        #expect(model.source(.homebrew)?.isEnabled == true)
        model.setSource(.zerobrew, enabled: true)
        #expect(model.source(.zerobrew)?.isEnabled == true)
    }

    @Test func resumeIsIgnoredUntilStartupFinished() async {
        let model = HopperyModel.preview()
        model.preferences.lastUpdateCheck = nil
        await model.resumeIfDue()
        #expect(model.operations.isEmpty)
        #expect(model.preferences.lastUpdateCheck == nil)
    }

    @Test func failedSourceKeepsItsUpdates() async {
        let model = HopperyModel.previewReplacing(backends: [
            .homebrew: ScriptedBackend(kind: .homebrew, outdatedError: .commandFailed(command: "brew outdated", exitCode: 1,
                                                                                      message: "A tap is broken.")),
            .zerobrew: ScriptedBackend(kind: .zerobrew),
        ])
        await model.checkForUpdates(userInitiated: false)
        #expect(model.updates[.cask("iterm2")] != nil)
        #expect(model.updates[.formula("jq")] != nil)
        #expect(model.lastUpdateCheckFailure == "Homebrew: A tap is broken.")

        let fixed = HopperyModel.previewReplacing(backends: [.homebrew: ScriptedBackend(kind: .homebrew), .zerobrew: ScriptedBackend(kind: .zerobrew)])
        // Apps that update themselves are included by default; here they are left out.
        fixed.preferences.includeSelfUpdatingApps = false
        await fixed.checkForUpdates(userInitiated: false)
        #expect(fixed.lastUpdateCheckFailure == nil)
        // Without --greedy, the self-updating Firefox update isn't reported any more.
        #expect(fixed.updates[.cask("firefox")] == nil)
    }

    @Test func checkWhileCheckingRunsAgainAndWaits() async throws {
        let calls = CallCounter()
        let model = HopperyModel.previewReplacing(backends: [
            .homebrew: ScriptedBackend(kind: .homebrew, outdatedDelay: .milliseconds(300), outdatedCalls: calls),
            .zerobrew: ScriptedBackend(kind: .zerobrew),
        ])
        async let first: Void = model.checkForUpdates(userInitiated: false)
        // Wait until the first check has started; a fixed sleep is flaky under load.
        var waited = 0
        while !model.isCheckingForUpdates, waited < 200 {
            try await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
        #expect(model.isCheckingForUpdates)
        // Settings may have changed since the running check started: it runs again, and this call waits for that.
        await model.checkForUpdates(userInitiated: false)
        #expect(calls.count == 2)
        #expect(!model.isCheckingForUpdates)
        await first
    }

    @Test func cancelledRefreshKeepsInstalledState() async {
        let model = HopperyModel.preview()
        model.hasLoadedInstalled = false
        let raycast = InstalledPackage(appID: .cask("raycast"), sourceID: .homebrew, token: "raycast", kind: .cask, installedVersion: "1.0")
        model.installed[.cask("raycast")] = raycast
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            await model.refreshInstalled()
        }
        await task.value
        #expect(model.installed[.cask("raycast")] == raycast)
        #expect(!model.hasLoadedInstalled)
        #expect(!model.isRefreshingInstalled)
    }

    @Test func recommendationsFollowChosenAppsNotDependencies() {
        let model = HopperyModel.preview(expertMode: true)
        func pkg(_ id: AppID, dependency: Bool = false) -> InstalledPackage {
            InstalledPackage(appID: id, sourceID: .homebrew, token: id.token, kind: id.kind, installedVersion: "1", isDependency: dependency)
        }
        model.installed = Dictionary(uniqueKeysWithValues: [
            pkg(.formula("node"), dependency: true), pkg(.formula("jq"), dependency: true),
            pkg(.formula("ripgrep"), dependency: true), pkg(.formula("ffmpeg")), pkg(.cask("vlc")),
        ].map { ($0.appID, $0) })
        let picks = model.recommendations(limit: 6)
        // Spotify is the only other app in VLC's categories; popular apps fill the rest of the shelf.
        #expect(picks.first?.id == .cask("spotify"))
        #expect(picks.count == 6)
        #expect(picks.allSatisfy { !$0.isCommandLine && model.installed[$0.id] == nil })
    }
}
