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
@Suite(.timeLimit(.minutes(1))) struct ModelTests {
    @Test func installStateReflectsInstalledAndUpdates() {
        let model = HopperyModel.preview()
        #expect(model.installState(for: .cask("iterm2")) == .updateAvailable(installed: "3.6.4", available: "3.6.6"))
        #expect(model.installState(for: .cask("rectangle")) == .installed(version: "0.92"))
        #expect(model.installState(for: .cask("raycast")) == .notInstalled)
    }

    @Test("Command line tools are in the store exactly in expert mode; they have no switch of their own")
    func commandLineToolsComeWithExpertMode() throws {
        let jq = try #require(HopperyModel.preview().app(.formula("jq")))
        #expect(!HopperyModel.preview().isVisible(jq))
        #expect(HopperyModel.preview(expertMode: true).isVisible(jq))

        let model = HopperyModel.preview()
        #expect(!model.preferences.showCommandLineTools)
        model.setExpertMode(true)
        #expect(model.preferences.showCommandLineTools && model.isVisible(jq))
        model.setExpertMode(false)
        #expect(!model.isVisible(jq))
    }

    @Test func effectiveOfferPrefersHigherPrioritySource() throws {
        let model = HopperyModel.preview(expertMode: true)
        let jq = try #require(model.app(.formula("jq")))
        #expect(model.effectiveOffer(for: jq)?.sourceID == .zerobrew)
        model.managerStatus[.zerobrew] = .notInstalled
        #expect(model.effectiveOffer(for: jq)?.sourceID == .homebrew)
    }

    @Test func missingManagerIsReported() throws {
        let model = HopperyModel.preview()
        model.managerStatus[.homebrew] = .notInstalled
        let firefox = try #require(model.app(.cask("firefox")))
        #expect(model.effectiveOffer(for: firefox) == nil)
        #expect(model.missingManager(for: firefox) == .homebrew)
        #expect(model.install(.cask("firefox")) == nil)
        #expect(model.bannerMessage?.kind == .problem)
    }

    @Test func installRunsThroughLaneAndFinishes() async throws {
        let model = HopperyModel.preview(pace: 0)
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
        let installing = Gate()
        var homebrew = ScriptedBackend(kind: .homebrew)
        homebrew.installGate = installing
        let model = HopperyModel.previewReplacing(backends: [.homebrew: homebrew, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        let first = try #require(model.install(.cask("raycast")))
        let second = try #require(model.install(.cask("obsidian")))
        await waitUntil { installing.waiting == 1 }
        #expect(first.state == .running)
        #expect(second.state == .queued)
        second.cancel()
        #expect(second.state == .cancelled)
        installing.open()
        await model.wait(for: [first, second])
        #expect(first.state == .succeeded)
        #expect(second.state == .cancelled)
    }

    @Test func movingSourcesChangesPriority() async {
        let catalog = CountingCatalog()
        let model = HopperyModel.previewReplacing(catalog: catalog)
        #expect(model.sources.map(\.id) == [.zerobrew, .homebrew])
        model.moveSource(.homebrew, by: -1)
        #expect(model.sources.map(\.id) == [.homebrew, .zerobrew])
        // The store is built again in the new order, which puts each app's offers in it (`effectiveOffer`).
        await model.snapshotTask?.value
        #expect(catalog.inputs.last?.sources.map(\.id) == [.homebrew, .zerobrew])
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
        let model = HopperyModel.preview(pace: 0)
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

    @Test("Before the app bundles were looked for, no app counts as missing")
    func nothingIsMissingBeforeTheBundlesWereLookedFor() {
        let model = HopperyModel.preview()
        model.openableApps = []
        model.hasFoundAppBundles = false
        #expect(!model.isAppMissing(.cask("iterm2")))
        #expect(model.pendingUpdates.contains { $0.appID == .cask("iterm2") })
    }

    @Test func approvalRequiredUpdatesAreNotAutomatic() async {
        let model = HopperyModel.preview()
        model.preferences.includeSelfUpdatingApps = true
        for id in model.updates.keys { model.updates[id]?.requiresApproval = true }
        await model.updateAll(automatic: true)
        #expect(model.operations.isEmpty)
    }

    /// Like the App Store: an app someone works in isn't quit for an update; it updates on a later pass.
    @Test func anAppThatRunsIsNotUpdatedAutomatically() {
        let model = HopperyModel.preview(pace: 0)
        func candidates() -> Set<AppID> { Set(model.automaticUpdateCandidates().map(\.appID)) }
        #expect(candidates() == [.cask("firefox"), .cask("iterm2")])
        model.isAppRunning = { bundleID, _ in bundleID == "com.googlecode.iterm2" }
        #expect(candidates() == [.cask("firefox")])
        model.isAppRunning = { _, path in path == "/Applications/iTerm.app" }
        #expect(candidates() == [.cask("firefox")])
        #expect(model.pendingUpdates.contains { $0.appID == .cask("iterm2") }, "Update All still has it")
    }

    @Test func anAppTurnedOffForAutomaticUpdatesWaitsForTheUser() {
        let model = HopperyModel.preview(pace: 0)
        model.preferences.setAutoUpdate(false, for: .cask("iterm2"))
        func candidates() -> Set<AppID> { Set(model.automaticUpdateCandidates().map(\.appID)) }
        #expect(candidates() == [.cask("firefox")])
        #expect(model.pendingUpdates.contains { $0.appID == .cask("iterm2") }, "Update All still has it")
        // Reset Settings keeps the choice made per app.
        model.preferences.resetToDefaults()
        #expect(candidates() == [.cask("firefox")])
        model.preferences.setAutoUpdate(true, for: .cask("iterm2"))
        #expect(candidates() == [.cask("firefox"), .cask("iterm2")])
    }

    @Test func updatesNeedingAdministratorRightsWaitUnlessTheHelperAnswers() async throws {
        let model = HopperyModel.preview(pace: 0)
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

    @Test func dismissedLeftoverPromptDoesNotUndoTheUninstall() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "leftovers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let leftover = folder.appending(path: "com.example.tool.plist")
        try Data().write(to: leftover)

        let model = HopperyModel.previewReplacing(leftovers: DismissedPromptLeftovers())
        let id = AppID.cask("iterm2")
        let op = try #require(model.uninstall(id, removeData: false,
                                              leftovers: [LeftoverItem(url: leftover, kind: .preferences)]))
        await model.wait(for: [op])
        // The package is gone; only the leftovers stayed.
        #expect(op.state == .succeeded)
        #expect(op.log.contains { $0.text.hasPrefix("The administrator prompt was cancelled") })
        #expect(op.log.contains { $0.text == leftover.path })
    }

    @Test("Removing a sandboxed app keeps macOS's answer about other apps' data; other removals ask nothing")
    func scanningAContainerKeepsTheAppDataAnswer() async throws {
        struct FoundLeftovers: LeftoverService {
            let kind: LeftoverItem.Kind
            func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem] {
                [LeftoverItem(url: URL(fileURLWithPath: "/Users/someone/Library/Containers/com.example.app"), kind: kind)]
            }
            func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                             reporter: OperationReporter) async throws {}
        }
        struct FixedSystem: SystemIntegrating {
            let answer: AppDataAccessStatus
            func status(of item: BackgroundItem) -> BackgroundItemStatus { .unavailable }
            func register(_ item: BackgroundItem) throws {}
            func unregister(_ item: BackgroundItem) async throws {}
            func openLoginItemsSettings() {}
            var selfUninstaller: any SelfUninstalling { UnavailableSelfUninstaller() }
            func appDataAccessStatus() async -> AppDataAccessStatus { answer }
        }
        let app = try #require(HopperyModel.preview().app(.cask("iterm2")))

        let plain = HopperyModel.previewReplacing(leftovers: FoundLeftovers(kind: .preferences),
                                                  system: FixedSystem(answer: .allowed))
        _ = await plain.scanLeftovers(for: app)
        #expect(plain.appDataAccess == .unknown)
        #expect(!plain.preferences.hasAskedForAppData)

        let sandboxed = HopperyModel.previewReplacing(leftovers: FoundLeftovers(kind: .containers),
                                                      system: FixedSystem(answer: .allowed))
        _ = await sandboxed.scanLeftovers(for: app)
        #expect(sandboxed.appDataAccess == .allowed)
        #expect(sandboxed.preferences.hasAskedForAppData)

        // A later launch with no other app's data to look at: macOS asks again at the next removal, but a refusal
        // lasts and leaves only Full Disk Access.
        var services = BrewServices.preview(pace: 0)
        services.system = FixedSystem(answer: .cannotTell)
        let later = HopperyModel(services: services, preferences: sandboxed.preferences, persistsSources: false)
        await later.refreshAppDataAccess(askIfNeeded: false)
        #expect(later.appDataAccess == .cannotTell)
        later.preferences.appDataWasAllowed = false
        await later.refreshAppDataAccess(askIfNeeded: false)
        #expect(later.appDataAccess == .notAllowed)
    }

    @Test func installGoesStraightToInstalledWithoutFlicker() async throws {
        let reading = Gate()
        var homebrew = ScriptedBackend(kind: .homebrew)
        homebrew.installedGate = reading
        let model = HopperyModel.previewReplacing(backends: [.homebrew: homebrew, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        let op = try #require(model.install(.cask("raycast")))
        // Installed, and the model reads the installed apps again: meanwhile the button never says Get.
        await waitUntil { op.isFinalizing && reading.waiting > 0 }
        #expect(model.installState(for: .cask("raycast")) == .working(.install, progress: 1))
        reading.open()
        await model.wait(for: [op])
        #expect(op.state == .succeeded)
    }

    @Test func inMemoryPreferencesDoNotPersist() {
        let prefs = Preferences.inMemory()
        prefs.expertMode = true
        #expect(prefs.expertMode)
        #expect(UserDefaults(suiteName: "com.benjaminhuebner.Hoppery.volatile")?.object(forKey: "Hoppery.expertMode") == nil)
        #expect(Preferences.inMemory().expertMode == false)
    }

    @Test("Each side of the store has its own categories in the sidebar; the formulae's start empty")
    func formulaCategoriesArePinnedOnTheirOwn() {
        let prefs = Preferences.inMemory()
        #expect(prefs.pinnedCategories(of: .formula).isEmpty)
        #expect(prefs.pinnedCategories(of: .cask) == Preferences.defaultPinnedCategories)

        // Developer Tools exists on both sides: pinning the formulae's leaves the apps' as it is.
        prefs.setPinned(.shell, true, kind: .formula)
        prefs.setPinned(.developerTools, true, kind: .formula)
        prefs.setPinned(.developerTools, true, kind: .formula)
        #expect(prefs.pinnedCategories(of: .formula) == [.shell, .developerTools])
        #expect(prefs.isPinned(.shell, kind: .formula) && !prefs.isPinned(.shell))
        #expect(prefs.pinnedCategories == Preferences.defaultPinnedCategories)

        prefs.setPinned(.developerTools, false, kind: .formula)
        #expect(prefs.pinnedCategories(of: .formula) == [.shell])
        #expect(prefs.isPinned(.developerTools), "the apps' Developer Tools is still pinned")

        // Shared between the user's Macs like the apps' categories, and gone with Reset Settings.
        #expect(prefs.sharedSettings().entries["pinnedFormulaCategories"]?.value == .strings(["shell"]))
        prefs.resetToDefaults()
        #expect(prefs.pinnedCategories(of: .formula).isEmpty)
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
        let model = HopperyModel.preview(expertMode: true, pace: 0)
        model.setSource(.zerobrew, enabled: false)
        await model.updateAll(automatic: true)
        #expect(!model.operations.contains { $0.sourceID == .zerobrew })
        // Homebrew is on, so its updates run.
        #expect(model.operations.contains { $0.sourceID == .homebrew && $0.state == .succeeded })
    }

    @Test func maintenanceLeavesTurnedOffManagerAlone() async {
        let model = HopperyModel.preview(pace: 0)
        model.setSource(.zerobrew, enabled: false)
        await model.performScheduledMaintenance()
        #expect(!model.operations.contains { $0.sourceID == .zerobrew })
        #expect(model.operations.contains { $0.kind == .maintenance && $0.sourceID == .homebrew })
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

    @Test func overlappingMaintenanceRunsOnePass() async {
        let catalog = CountingCatalog()
        let model = HopperyModel.previewReplacing(catalog: catalog)
        model.preferences.lastHomebrewUpdate = .now
        model.preferences.lastZerobrewUpdate = .now
        model.preferences.autoUpdateApps = false
        async let first = model.performScheduledMaintenance()
        async let second = model.performScheduledMaintenance()
        #expect(await (first, second) == (true, true))
        #expect(catalog.snapshotLoads.count == 1)
        #expect(model.preferences.lastUpdateCheck.map { $0 > .now.addingTimeInterval(-60) } == true)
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
    }

    @Test func appsThatUpdateThemselvesCanBeLeftOut() async {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: ScriptedBackend(kind: .homebrew), .zerobrew: ScriptedBackend(kind: .zerobrew)])
        // Apps that update themselves are included by default; here they are left out.
        model.preferences.includeSelfUpdatingApps = false
        await model.checkForUpdates(userInitiated: false)
        #expect(model.lastUpdateCheckFailure == nil)
        // Without --greedy, the self-updating Firefox update isn't reported any more; the others are.
        #expect(model.updates[.cask("firefox")] == nil)
        #expect(model.updates[.cask("iterm2")] != nil)
    }

    @Test func checkWhileCheckingRunsAgainAndWaits() async throws {
        let calls = CallCounter()
        let model = HopperyModel.previewReplacing(backends: [
            .homebrew: ScriptedBackend(kind: .homebrew, outdatedDelay: .milliseconds(300), outdatedCalls: calls),
            .zerobrew: ScriptedBackend(kind: .zerobrew),
        ])
        async let first: Void = model.checkForUpdates(userInitiated: false)
        // Wait until the first check has started; a fixed sleep is flaky under load.
        await waitUntil { model.isCheckingForUpdates }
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

    @Test func sharedBundleNameBelongsToTheMainCask() {
        func cask(_ token: String, installs: Int) -> CatalogApp {
            CatalogApp(id: .cask(token), kind: .cask, name: "Firefox", installs30d: installs, appArtifacts: ["Firefox.app"])
        }
        let main = cask("firefox", installs: 500), beta = cask("firefox@beta", installs: 900), esr = cask("firefox@esr", installs: 900)
        for order in [[main, beta, esr], [main, esr, beta], [beta, main, esr], [beta, esr, main], [esr, main, beta], [esr, beta, main]] {
            #expect(HopperyModel.artifactIndex(for: order)["firefox.app"] == .cask("firefox"))
        }
        // Among variants: the more popular one, then the id.
        #expect(HopperyModel.artifactIndex(for: [esr, beta])["firefox.app"] == .cask("firefox@beta"))
        #expect(HopperyModel.artifactIndex(for: [cask("firefox@esr", installs: 901), beta])["firefox.app"] == .cask("firefox@esr"))
    }

    /// A bundle in Applications that matches a cask nothing installed counts as installed outside Hoppery; one at the
    /// path an installed cask manages (another variant of the same app) doesn't, however the path is written.
    @Test func appsOnDiskAreExternalOnlyWhereNoPackageManagesThem() {
        let index: [String: AppID] = ["firefox.app": .cask("firefox"), "rectangle.app": .cask("rectangle"),
                                      "iterm.app": .cask("iterm2")]
        let esr = InstalledPackage(appID: .cask("firefox@esr"), sourceID: .homebrew, token: "firefox@esr", kind: .cask,
                                   installedVersion: "140.0", appPath: URL(fileURLWithPath: "/Applications/Firefox.app"))
        let iterm = InstalledPackage(appID: .cask("iterm2"), sourceID: .homebrew, token: "iterm2", kind: .cask,
                                     installedVersion: "3.6.4")
        let found = [
            "firefox.app": URL(fileURLWithPath: "/Applications/./Firefox.app"),
            "rectangle.app": URL(fileURLWithPath: "/Applications/./Rectangle.app"),
            "iterm.app": URL(fileURLWithPath: "/Applications/iTerm.app"),
            "unknown.app": URL(fileURLWithPath: "/Applications/Unknown.app"),
        ]
        let external = HopperyModel.externalApps(found: found, artifactIndex: index,
                                                 installed: [esr.appID: esr, iterm.appID: iterm])
        #expect(external == [.cask("rectangle"): URL(fileURLWithPath: "/Applications/./Rectangle.app")])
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
