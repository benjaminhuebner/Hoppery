//
//  OnboardingFlowTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.10.26.
//

@testable import BrewCore
@testable import FeatureOnboarding
import Foundation
import Testing

extension OnboardingFlow {
    /// Goes forward until `target` shows; fails when the run's pages don't have it.
    func goForward(to target: OnboardingStep, _ model: HopperyModel,
                   sourceLocation: SourceLocation = #_sourceLocation) throws {
        for _ in OnboardingStep.allCases where step != target { goForward(model) }
        try #require(step == target, "\(target) isn't among \(steps)", sourceLocation: sourceLocation)
    }
}

/// Which page the onboarding is on, and what a relaunch in the middle carries on with.
@MainActor
@Suite("Onboarding: carrying on after a relaunch", .timeLimit(.minutes(1)))
struct OnboardingResumeTests {
    @Test func aRunWritesWhereItIsAndTheNextLaunchCarriesOnThere() throws {
        let model = HopperyModel.previewFirstLaunch()
        let preferences = model.preferences
        let flow = OnboardingFlow(resuming: preferences)
        #expect(flow.step == .welcome && preferences.onboardingResumeStep == nil)

        flow.goForward(model)
        #expect(flow.step == .mode)
        #expect(preferences.onboardingResumeStep == OnboardingStep.mode.rawValue)
        #expect(preferences.onboardingResumePlan == flow.steps.map(\.rawValue))
        try flow.goForward(to: .appManagement, model)

        // Hoppery is quit here (macOS's "Quit & Reopen" once App Management is turned on) and opened again.
        let reopened = OnboardingFlow(resuming: preferences)
        #expect(reopened.step == .appManagement)
        #expect(reopened.steps == flow.steps, "the same pages, so the dots and Back are as before")
        #expect(reopened.openedSettings == [.appManagement], "the page knows the user has been to System Settings")
        #expect(!reopened.isFirstStep)
        reopened.goBack()
        let page = try #require(flow.steps.firstIndex(of: .appManagement))
        #expect(reopened.step == flow.steps[page - 1])
    }

    @Test func aFinishedOnboardingStartsAtWelcomeAndWritesNothing() {
        let model = HopperyModel.previewFirstLaunch()
        let flow = OnboardingFlow(resuming: model.preferences)
        flow.goForward(model)
        flow.goForward(model)
        #expect(model.preferences.onboardingResumeStep != nil)

        model.completeOnboarding()
        #expect(model.preferences.onboardingResumeStep == nil && model.preferences.onboardingResumePlan.isEmpty)

        // Window → Welcome to Hoppery shows the pages again: from the start, and without leaving a page behind
        // that the next launch would open on.
        let again = OnboardingFlow(resuming: model.preferences)
        #expect(again.step == .welcome)
        again.goForward(model)
        #expect(model.preferences.onboardingResumeStep == nil)
    }

    @Test func aSavedPageWithoutAUsableListOfPagesGetsEveryPage() {
        let preferences = Preferences.inMemory()
        preferences.onboardingResumeStep = OnboardingStep.appData.rawValue
        for plan in [[], [0, 1, 5], [5, 4, 3, 2, 1, 0], [1, 4, 5], [0, 4, 99]] {
            preferences.onboardingResumePlan = plan
            let flow = OnboardingFlow(resuming: preferences)
            #expect(flow.step == .appData, "\(plan)")
            #expect(flow.steps == OnboardingStep.allCases, "\(plan)")
        }
        // A plan that left a permission out because it was in place is kept.
        preferences.onboardingResumePlan = [0, 1, 4, 5]
        #expect(OnboardingFlow(resuming: preferences).steps == [.welcome, .mode, .appData, .setup])

        // Nothing to carry on with: Welcome, or a page number that isn't one.
        preferences.onboardingResumeStep = 0
        #expect(OnboardingFlow(resuming: preferences).step == .welcome)
        preferences.onboardingResumeStep = 42
        #expect(OnboardingFlow(resuming: preferences).step == .welcome)
    }

    @Test func appManagementThatCantBeCheckedLetsThePersonContinueOnceTheyWereSentToSystemSettings() throws {
        let model = HopperyModel.previewFirstLaunch()
        let flow = OnboardingFlow(resuming: model.preferences)
        try flow.goForward(to: .appManagement, model)
        model.appManagement = .cannotTell
        #expect(!flow.cannotConfirm(.appManagement, model: model), "not before they were sent there")

        flow.markOpenedSettings(.appManagement)
        #expect(flow.cannotConfirm(.appManagement, model: model))
        #expect(!flow.cannotConfirm(.appData, model: model))

        model.appManagement = .notAllowed
        #expect(!flow.cannotConfirm(.appManagement, model: model), "macOS said no: the page asks again")
        model.appManagement = .allowed
        #expect(flow.isGranted(.appManagement, model: model))
    }
}

@MainActor
@Suite("Onboarding: the sheet's height", .timeLimit(.minutes(1)))
struct OnboardingHeightTests {
    @Test func theSheetIsAsDesignedWhereItFitsAndLowerOnALowScreen() {
        // The full 620 points down to a 742-point screen: toolbar, sheet and 70 points under it.
        #expect(OnboardingMetrics.fittingHeight(screenHeight: 944) == 620)
        #expect(OnboardingMetrics.fittingHeight(screenHeight: 742) == 620)
        // A lower screen: what is left in the window.
        #expect(OnboardingMetrics.fittingHeight(screenHeight: 615) == 493)
        // With the Dock showing too: never lower than the pages can scroll in.
        #expect(OnboardingMetrics.fittingHeight(screenHeight: 550) == OnboardingMetrics.minimumHeight)
        #expect(OnboardingMetrics.fittingHeight(screenHeight: nil) == 620)
    }
}

/// The permission pages: the footer's accent button is the page's own step, and going without is a separate line
/// above it, so pressing the button at the bottom right never skips a permission.
@MainActor
@Suite("Onboarding: the permission pages' button", .timeLimit(.minutes(1)))
struct OnboardingPermissionActionTests {
    @Test func theAccentButtonLeadsThroughThePasswordPage() {
        let model = HopperyModel.previewFirstLaunch()
        let flow = OnboardingFlow(resuming: model.preferences)
        #expect(flow.permissionAction(model) == nil && flow.alternative(model) == nil, "Welcome has Continue")
        flow.goForward(model)
        flow.goForward(model)
        #expect(flow.step == .password)

        // Being registered: the step is named, but there is nothing to press yet.
        #expect(flow.permissionAction(model) == PermissionAction(title: "Open System Settings", isEnabled: false))
        model.backgroundItems[.helper] = .requiresApproval
        #expect(flow.permissionAction(model) == PermissionAction(title: "Open System Settings"))
        #expect(flow.alternative(model)?.button == "Use Password Instead")
        flow.performPermissionAction(model)
        #expect(flow.openedSettings == [.password])

        // Allowed: the second step.
        model.backgroundItems[.helper] = .enabled
        model.helperHasPassword = false
        #expect(flow.permissionAction(model) == PermissionAction(title: "Enter Password…"))
        flow.performPermissionAction(model)
        #expect(flow.asksForPassword)
        #expect(flow.step == .password, "pressing the accent button never leaves the page")

        // The helper doesn't answer: nothing to do here, so the button is Continue; the way around stays.
        model.helperHasPassword = nil
        #expect(flow.permissionAction(model) == nil)
        #expect(flow.alternative(model) != nil)

        // Done: Continue, and nothing to go around.
        model.helperHasPassword = true
        #expect(flow.permissionAction(model) == nil && flow.alternative(model) == nil)
    }

    @Test func goingWithoutAPermissionIsItsOwnChoice() throws {
        let model = HopperyModel.previewFirstLaunch()
        let flow = OnboardingFlow(resuming: model.preferences)
        try flow.goForward(to: .appManagement, model)
        model.appManagement = .notAllowed
        #expect(flow.permissionAction(model) == PermissionAction(title: "Open System Settings"))
        #expect(flow.alternative(model)?.button == "Set Up Later")

        // The accent button sends the user to System Settings and stays on the page.
        flow.performPermissionAction(model)
        #expect(flow.step == .appManagement && flow.openedSettings.contains(.appManagement))

        // A Mac where it can't be checked: once they have been there, Continue.
        model.appManagement = .cannotTell
        #expect(flow.permissionAction(model) == nil && flow.alternative(model) == nil)

        model.appManagement = .notAllowed
        flow.chooseAlternative(model)
        #expect(flow.step == .appData, "Set Up Later moves on")
        #expect(flow.alternative(model)?.button == "Set Up Later")
    }

    /// A new Mac: no other app keeps data in a container yet, so macOS has nothing to ask about.
    @Test func allowAccessOnANewMacSaysWhenMacOSWillAskAndLetsThePersonContinue() async throws {
        let model = HopperyModel.previewFirstLaunch()
        let flow = OnboardingFlow(resuming: model.preferences)
        try flow.goForward(to: .appData, model)
        #expect(!flow.isGranted(.appData, model: model))
        #expect(flow.permissionAction(model) == PermissionAction(title: "Allow Access…"))

        flow.performPermissionAction(model)
        for _ in 0..<200 where !flow.hadNothingToAskAbout { try await Task.sleep(for: .milliseconds(10)) }

        #expect(model.appDataAccess == .cannotTell && !model.preferences.hasAskedForAppData)
        #expect(flow.isGranted(.appData, model: model), "nothing to do here: the page moves on")
        #expect(flow.permissionAction(model) == nil && flow.alternative(model) == nil, "Continue, nothing to go around")
    }
}

/// macOS 27 never asks about other apps' data: only Full Disk Access gives it, and checking for it asks nothing.
@MainActor
@Suite("Onboarding: app data through Full Disk Access", .timeLimit(.minutes(1)))
struct OnboardingFullDiskAccessTests {
    /// Only Full Disk Access; a check answers `answer`.
    private struct FullDiskAccessSystem: SystemIntegrating {
        let answer: AppDataAccessStatus
        func status(of item: BackgroundItem) -> BackgroundItemStatus { .unavailable }
        func register(_ item: BackgroundItem) throws {}
        func unregister(_ item: BackgroundItem) async throws {}
        func openLoginItemsSettings() {}
        var selfUninstaller: any SelfUninstalling { UnavailableSelfUninstaller() }
        func appDataAccessStatus() async -> AppDataAccessStatus { answer }
        var appDataNeedsFullDiskAccess: Bool { true }
    }

    private static func firstLaunch(_ answer: AppDataAccessStatus) -> HopperyModel {
        var services = BrewServices.preview
        services.system = FullDiskAccessSystem(answer: answer)
        let model = HopperyModel(services: services, preferences: .inMemory(), persistsSources: false)
        model.managerStatus = [.homebrew: .notInstalled, .zerobrew: .notInstalled]
        return model
    }

    @Test func thePageSendsThePersonToFullDiskAccess() async throws {
        let model = Self.firstLaunch(.notAllowed)
        // Nothing asks, so the check runs before anybody pressed anything.
        await model.refreshAppDataAccess(askIfNeeded: false)
        #expect(model.appDataAccess == .notAllowed)

        let flow = OnboardingFlow(resuming: model.preferences)
        try flow.goForward(to: .appData, model)
        #expect(flow.usesFullDiskAccess(model))
        #expect(flow.permissionAction(model) == PermissionAction(title: "Open System Settings"))
        #expect(flow.alternative(model)?.button == "Set Up Later")

        flow.performPermissionAction(model)
        #expect(flow.openedSettings.contains(.appData))
        #expect(!flow.isAskingForAppData, "nothing to ask: only System Settings")
    }

    @Test func fullDiskAccessThatIsOnLeavesThePageOut() async {
        let model = Self.firstLaunch(.allowed)
        await model.refreshAppDataAccess(askIfNeeded: false)
        let flow = OnboardingFlow(resuming: model.preferences)
        flow.goForward(model)
        #expect(!flow.steps.contains(.appData))
    }

    /// Without other apps' data to look at, Full Disk Access is still what it takes: the page stays.
    @Test func cantTellIsNotAllowed() async {
        let model = Self.firstLaunch(.cannotTell)
        model.preferences.hasAskedForAppData = true
        await model.refreshAppDataAccess(askIfNeeded: false)
        let flow = OnboardingFlow(resuming: model.preferences)
        #expect(!flow.isGranted(.appData, model: model))
    }
}

/// The bars above the permission pages that say what was allowed and which page this is.
@MainActor
@Suite("Onboarding: permission progress", .timeLimit(.minutes(1)))
struct OnboardingPermissionProgressTests {
    private static func states(_ flow: OnboardingFlow, _ model: HopperyModel) -> [OnboardingStep: PermissionProgress.State] {
        Dictionary(uniqueKeysWithValues: flow.permissionProgress(model).map { ($0.step, $0.state) })
    }

    @Test func itMarksWhatWasAllowedAndThisPage() {
        let model = HopperyModel.previewFirstLaunch()
        let preferences = Preferences.inMemory()
        preferences.onboardingResumeStep = OnboardingStep.appManagement.rawValue
        preferences.onboardingResumePlan = [0, 1, 2, 3, 4, 5]
        let flow = OnboardingFlow(resuming: preferences)
        #expect(flow.permissionProgress(model).map(\.title) == ["Password", "App Management", "App Data"])

        model.preferences.adminAccess = .password
        #expect(Self.states(flow, model) == [.password: .done, .appManagement: .current, .appData: .upcoming])

        // Allowed on its page: the page's own entry gets its check at once.
        model.appManagement = .allowed
        #expect(Self.states(flow, model)[.appManagement] == .done)
    }

    /// After "Quit & Reopen" App Management is unknown again in the new process; looking would post a notification
    /// when it was set up later. The run remembers it was allowed.
    @Test func whatWasAllowedSurvivesARelaunch() {
        let preferences = Preferences.inMemory()
        preferences.onboardingResumeStep = OnboardingStep.appManagement.rawValue
        preferences.onboardingResumePlan = [0, 1, 3, 4, 5]
        let model = HopperyModel.previewFirstLaunch()
        let before = OnboardingFlow(resuming: preferences)
        before.noteAllowed(.appManagement)
        #expect(preferences.onboardingResumeAllowed == [OnboardingStep.appManagement.rawValue])

        preferences.onboardingResumeStep = OnboardingStep.appData.rawValue
        let after = OnboardingFlow(resuming: preferences)
        #expect(model.appManagement == .unknown)
        #expect(Self.states(after, model) == [.appManagement: .done, .appData: .current])
    }

    /// A page passed with "Set Up Later" isn't still to come; the progress shows only on the permission pages.
    @Test func aPagePassedLaterIsSkipped() {
        let model = HopperyModel.previewFirstLaunch()
        let preferences = Preferences.inMemory()
        preferences.onboardingResumeStep = OnboardingStep.appData.rawValue
        preferences.onboardingResumePlan = [0, 1, 3, 4, 5]
        let flow = OnboardingFlow(resuming: preferences)
        #expect(Self.states(flow, model) == [.appManagement: .skipped, .appData: .current])

        flow.goForward(model)
        #expect(flow.step == .setup)
        #expect(flow.permissionProgress(model).isEmpty)
    }

    @Test func onePermissionPageNeedsNoProgress() {
        let preferences = Preferences.inMemory()
        preferences.onboardingResumeStep = OnboardingStep.appData.rawValue
        preferences.onboardingResumePlan = [0, 1, 4, 5]
        #expect(OnboardingFlow(resuming: preferences).permissionProgress(HopperyModel.previewFirstLaunch()).isEmpty)
    }

    /// A permission allowed while its page shows is shown as done for a moment, then the next page opens; a page gone
    /// back to stays where it is.
    @Test func anAllowedPageShowsItThenMovesOn() async throws {
        let model = HopperyModel.previewFirstLaunch()
        let flow = OnboardingFlow(resuming: model.preferences)
        flow.successPause = .milliseconds(20)
        try flow.goForward(to: .appManagement, model)
        model.appManagement = .allowed
        #expect(flow.permissionAction(model) == nil, "Continue goes on at once")
        #expect(flow.nextAfter(.appManagement, model: model) == "App Data")

        flow.permissionAllowed(.appManagement, model: model)
        #expect(flow.step == .appManagement, "it shows first")
        for _ in 0..<100 where flow.step == .appManagement { try await Task.sleep(for: .milliseconds(10)) }
        #expect(flow.step == .appData)

        flow.goBack()
        flow.permissionAllowed(.appManagement, model: model)
        try await Task.sleep(for: .milliseconds(100))
        #expect(flow.step == .appManagement)
    }
}

/// The last page offers the apps of the user's other Mac, once.
@MainActor
@Suite("Onboarding: apps of another Mac", .timeLimit(.minutes(1)))
struct OnboardingAppsOfferTests {
    private static func otherMac() -> MacAppList {
        MacAppList(id: "air", name: "Work MacBook Air", updatedAt: .now,
                   list: AppList(entries: [.cask("maccy"), .cask("obsidian")]).text(header: []))
    }

    /// A first run on its last page with everything set up, as the preview model has it.
    private static func readyFlow(cloud: InMemoryAppListCloud, canOfferApps: Bool = true) -> (OnboardingFlow, HopperyModel) {
        var services = BrewServices.preview
        services.appListCloud = cloud
        let reference = HopperyModel.preview(onboarded: false)
        let model = HopperyModel(services: services, preferences: reference.preferences, persistsSources: false)
        model.sources = reference.sources
        model.snapshot = reference.snapshot
        model.catalogPhase = .loaded
        model.managerStatus = reference.managerStatus
        model.installed = reference.installed
        model.hasLoadedInstalled = true
        model.startCloudLists()
        let flow = OnboardingFlow(step: .setup, detectsManagers: false)
        flow.canOfferApps = canOfferApps
        return (flow, model)
    }

    @Test func theLastPageOffersThemOnceEverythingIsReady() {
        let (flow, model) = Self.readyFlow(cloud: InMemoryAppListCloud([Self.otherMac()]))
        #expect(flow.isSetupComplete(model))
        #expect(flow.appsOffer(model)?.id == "air")
        #expect(model.installableCount(from: Self.otherMac()) > 0)

        // Finished without taking it: it still was the offer. No sheet afterwards, and not in a later run of the
        // welcome pages.
        flow.complete(model)
        #expect(model.preferences.hasCompletedOnboarding && model.preferences.hasOfferedCloudList)
        #expect(model.cloudListToOffer == nil)
        #expect(flow.appsOffer(model) == nil)
    }

    @Test func nothingIsOfferedWithoutAListOrBeforeTheSetupIsDone() {
        let (flow, model) = Self.readyFlow(cloud: InMemoryAppListCloud())
        #expect(flow.appsOffer(model) == nil)
        flow.complete(model)
        #expect(!model.preferences.hasOfferedCloudList, "a list that arrives later is still offered once, in its sheet")

        let (waiting, other) = Self.readyFlow(cloud: InMemoryAppListCloud([Self.otherMac()]))
        other.catalogPhase = .loading
        #expect(waiting.appsOffer(other) == nil, "not while the setup still runs")

        let (preview, third) = Self.readyFlow(cloud: InMemoryAppListCloud([Self.otherMac()]), canOfferApps: false)
        #expect(preview.appsOffer(third) == nil, "not where nothing could show the list")
    }

    @Test func theWelcomePagesShownAgainOfferNothing() {
        let (flow, model) = Self.readyFlow(cloud: InMemoryAppListCloud([Self.otherMac()]))
        model.preferences.hasCompletedOnboarding = true
        #expect(flow.appsOffer(model) == nil)
    }
}
