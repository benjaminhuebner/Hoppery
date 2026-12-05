//
//  OnboardingFlow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import Accessibility
import BrewCore
import BrewDesign
import Observation
import SwiftUI

/// The onboarding pages: welcome, mode, one page per macOS permission (left out when already granted,
/// `OnboardingFlow.plan`), and the setup. Homebrew starts installing as soon as no password is needed, so it is
/// usually done by the last page.
enum OnboardingStep: Int, CaseIterable, Comparable {
    case welcome, mode, password, appManagement, appData, setup

    static func < (lhs: OnboardingStep, rhs: OnboardingStep) -> Bool { lhs.rawValue < rhs.rawValue }

    /// A page that asks macOS for something.
    var isPermission: Bool {
        switch self {
        case .password, .appManagement, .appData: true
        case .welcome, .mode, .setup: false
        }
    }
}

/// What one package manager row on the Setup step shows.
enum ManagerRowState {
    /// Detection hasn't answered yet.
    case checking
    case installed(BackendStatus?)
    /// Installed, but it can't run until the user resolves this (Xcode's license agreement).
    case blocked(BackendBlocker)
    case missing
    /// Queued behind the other manager's install (they never run at the same time).
    case waiting
    case working(BrewOperation)
    /// The last install failed. `operation` is nil when Hoppery has no backend for this manager.
    case failed(BrewOperation?, message: String)

    var isBusy: Bool {
        switch self {
        case .waiting, .working: true
        case .checking, .installed, .blocked, .missing, .failed: false
        }
    }
}

/// What the Apps row (the catalog) on the Setup step shows.
enum CatalogRowState: Equatable {
    /// The app is still starting up; the catalog load hasn't begun.
    case waiting
    case loading
    case loaded
    case failed(String)
}

/// Where Hoppery's helper stands on the password page.
enum HelperPhase: Equatable {
    /// Being registered: nothing to press yet.
    case preparing
    /// Registered: waiting for the switch in System Settings.
    case approval
    /// Allowed: waiting for the password.
    case password
    /// Allowed, but it doesn't answer.
    case silent
}

/// The footer's accent button on a permission page (`OnboardingFlow.permissionAction`).
struct PermissionAction: Equatable {
    var title: String
    var isEnabled = true
}

/// The line above the footer of a permission page (`OnboardingFlow.alternative`).
struct PermissionAlternative: Equatable {
    var sentence: String
    var button: String
    var isEnabled = true
}

/// Direction of the last step change. A reference type, so a transition captured when a step was rendered still
/// reads the current direction when that step is removed.
final class StepMotion {
    var isForward = true
}

/// State of one onboarding run: the current step, manager detection and the install queue. Lives as long as the
/// onboarding view, so going back and forth keeps progress.
@Observable
final class OnboardingFlow {
    private(set) var step: OnboardingStep
    @ObservationIgnored let motion = StepMotion()

    private var isDetecting = false
    private var hasDetected: Bool

    /// Shows the Terminal output under the setup steps. Open in expert mode: it follows the mode chosen on step 2
    /// until the user opens or closes it on the Setup step.
    private(set) var showsDetails = false
    @ObservationIgnored private var hasToggledDetails = false

    private var installOperations: [SourceKind: BrewOperation] = [:]
    /// Managers waiting for their install to start, in order.
    private var waitingInstalls: [SourceKind] = []
    private var unavailableManagers: Set<SourceKind> = []
    private var isInstalling = false

    /// Managers the Setup step already started installing on its own. After a cancel or a failure it doesn't start
    /// them again; the row offers Install or Try Again instead.
    @ObservationIgnored private var autoStarted: Set<SourceKind> = []
    @ObservationIgnored private var detectionTask: Task<Void, Never>?
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var hasPrepared = false

    /// Where a first run writes the page it is on, so a relaunch carries on there. Nil when the welcome pages are
    /// only shown again (Window → Welcome to Hoppery) and in previews.
    @ObservationIgnored private var progress: Preferences?
    /// The permission pages the user already went to System Settings for (the page then says what to do there).
    /// A run that carries on at a permission page counts as that: macOS quit Hoppery from there.
    private(set) var openedSettings: Set<OnboardingStep> = []

    /// - Parameters:
    ///   - step: the step to start on (previews start in the middle).
    ///   - detectsManagers: run package manager detection when the flow appears. Previews turn it off to show the
    ///     model's manager status as is.
    init(step: OnboardingStep = .welcome, detectsManagers: Bool = true) {
        self.step = step
        self.hasDetected = !detectsManagers
    }

    /// Resumes an interrupted first run (macOS offers "Quit & Reopen" once App Management is on) at its saved page.
    /// After a completed onboarding it starts at Welcome and writes nothing.
    convenience init(resuming preferences: Preferences) {
        self.init()
        guard !preferences.hasCompletedOnboarding else { return }
        progress = preferences
        guard let saved = preferences.onboardingResumeStep.flatMap(OnboardingStep.init(rawValue:)), saved > .welcome
        else { return }
        let savedPlan = preferences.onboardingResumePlan.compactMap(OnboardingStep.init(rawValue:))
        plan = Self.isPlan(savedPlan, with: saved) ? savedPlan : OnboardingStep.allCases
        step = saved
        allowedPages = Set(preferences.onboardingResumeAllowed.compactMap(OnboardingStep.init(rawValue:)))
        if saved.isPermission { openedSettings.insert(saved) }
    }

    /// The permission pages of this run that were allowed, kept across "Quit & Reopen" (`permissionProgress`).
    private(set) var allowedPages: Set<OnboardingStep> = []

    /// A permission page saw its permission in place. True the first time in this run.
    @discardableResult
    func noteAllowed(_ page: OnboardingStep) -> Bool {
        guard page.isPermission, allowedPages.insert(page).inserted else { return false }
        saveProgress()
        return true
    }

    /// How long a page shows that its permission is in place before the next page opens.
    var successPause: Duration = .seconds(2)

    /// A permission page saw its permission in place: the first time in this run, the page shows it for
    /// `successPause`, then the next one opens (Continue goes sooner). A page gone back to stays.
    func permissionAllowed(_ page: OnboardingStep, model: HopperyModel) {
        guard noteAllowed(page) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: successPause)
            guard self.step == page else { return }
            self.goForward(model)
        }
    }

    /// What follows `page` in this run, for its success state: the next permission page's name, or the setup.
    func nextAfter(_ page: OnboardingStep, model: HopperyModel) -> String? {
        guard let index = steps.firstIndex(of: page), index + 1 < steps.count else { return nil }
        let next = steps[index + 1]
        return next.isPermission
            ? progressTitle(next, model: model)
            : String(localized: "Finishing setup", bundle: #bundle)
    }

    /// The user was sent to System Settings for this page's permission.
    func markOpenedSettings(_ step: OnboardingStep) {
        openedSettings.insert(step)
    }

    /// App Management can't be looked up on a Mac without an app from another developer (a new Mac: `cannotTell`).
    /// Once the user has been to System Settings for it, the page can't learn more, also not after "Quit &
    /// Reopen": it says so and lets them continue instead of sending them there again.
    func cannotConfirm(_ step: OnboardingStep, model: HopperyModel) -> Bool {
        step == .appManagement && openedSettings.contains(.appManagement) && model.appManagement == .cannotTell
    }

    /// A saved list of pages can be carried on: in order, from Welcome to the setup, with the page it stopped on.
    private static func isPlan(_ steps: [OnboardingStep], with step: OnboardingStep) -> Bool {
        steps.first == .welcome && steps.last == .setup && steps.contains(step)
            && zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 }
    }

    /// Writes where the run is (a first run only).
    private func saveProgress() {
        guard let progress, !progress.hasCompletedOnboarding else { return }
        progress.onboardingResumeStep = step.rawValue
        progress.onboardingResumePlan = (plan ?? []).map(\.rawValue)
        progress.onboardingResumeAllowed = allowedPages.map(\.rawValue).sorted()
    }

    /// Seeds view state from the saved preferences once.
    func prepare(_ model: HopperyModel) {
        guard !hasPrepared else { return }
        hasPrepared = true
        showsDetails = model.preferences.expertMode
    }

    /// The mode chosen on step 2.
    func modeChanged(expert: Bool) {
        guard !hasToggledDetails else { return }
        showsDetails = expert
    }

    /// The user opened or closed the Terminal output on the Setup step.
    func setShowsDetails(_ shown: Bool) {
        hasToggledDetails = true
        showsDetails = shown
    }

    // MARK: - Navigation

    var isFirstStep: Bool { step == .welcome }
    var isLastStep: Bool { step == .setup }

    /// The pages this run goes through, decided when the user leaves the welcome page (by then Hoppery knows
    /// which permissions are in place): a permission that's already granted isn't asked for. Nil until then.
    private(set) var plan: [OnboardingStep]?

    /// The pages in order (all of them until the plan is made).
    var steps: [OnboardingStep] { plan ?? OnboardingStep.allCases }

    private func makePlan(_ model: HopperyModel) {
        plan = OnboardingStep.allCases.filter { step in
            guard step.isPermission else { return true }
            if step == .password, model.backgroundItems[.helper] == .unavailable { return false }
            return !isGranted(step, model: model)
        }
        saveProgress()
    }

    /// Whether a permission page's permission is in place (always true for other pages).
    func isGranted(_ step: OnboardingStep, model: HopperyModel) -> Bool {
        #if DEBUG
        if OnboardingDebug.granted { return true }
        #endif
        switch step {
        case .password:
            guard model.preferences.adminAccess == .helper else { return true }
            return model.backgroundItems[.helper] == .enabled && model.helperHasPassword == true
        case .appManagement:
            return model.appManagement == .allowed
        case .appData:
            if model.appDataNeedsFullDiskAccess { return model.appDataAccess == .allowed }
            // Asked, and macOS can't be asked here (no other app's data to look at yet): nothing to do now.
            return model.appDataAccess == .allowed
                || ((model.preferences.hasAskedForAppData || hadNothingToAskAbout) && model.appDataAccess == .cannotTell)
        case .welcome, .mode, .setup:
            return true
        }
    }

    /// How full the glass on the left is: it fills with every page and is full when the setup is done.
    func glassLevel(_ model: HopperyModel) -> Double {
        if step == .setup { return isSetupComplete(model) ? 1 : 0.9 }
        let index = Double(steps.firstIndex(of: step) ?? 0)
        let last = Double(max(steps.count - 1, 1))
        return 0.38 + 0.52 * index / last
    }

    func goForward(_ model: HopperyModel) {
        if step == .welcome, plan == nil { makePlan(model) }
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return }
        move(to: steps[index + 1])
    }

    func goBack() {
        guard let index = steps.firstIndex(of: step), index > 0 else { return }
        move(to: steps[index - 1])
    }

    private func move(to newStep: OnboardingStep) {
        guard newStep != step else { return }
        motion.isForward = newStep > step
        withBrewAnimation(Theme.Motion.smooth) {
            step = newStep
        }
        saveProgress()
    }

    // MARK: - Password

    /// True while "Use Password Instead" switches Hoppery to asking for the password.
    private var isSwitchingToPassword = false
    /// Why the switch to the password failed, shown under the password page's steps.
    private(set) var passwordFailure: String?

    /// "Use Password Instead" (the password page's footer): the user doesn't want the helper, so Hoppery asks
    /// for the password when an app needs it. The page then counts as done and moves on, and Homebrew can start.
    private func usePassword(_ model: HopperyModel) async {
        guard !isSwitchingToPassword else { return }
        isSwitchingToPassword = true
        passwordFailure = nil
        do {
            try await model.setAdminAccess(.password)
        } catch let error where !error.isCancellation {
            // Already one whole "Couldn’t …" sentence with the next step; a prefix would say it twice.
            passwordFailure = error.brewMessage
        } catch {}
        isSwitchingToPassword = false
    }

    // MARK: - Permission pages

    /// The password page's sheet for the password is up.
    var asksForPassword = false
    /// macOS's question about other apps' data is up.
    private(set) var isAskingForAppData = false
    /// The user pressed Allow Access… and macOS had nothing to ask about: no other app keeps data on this Mac yet
    /// (a new Mac). The page then says that macOS will ask at the first removal and moves on.
    private(set) var hadNothingToAskAbout = false

    /// Where the helper stands (the password page).
    func helperPhase(_ model: HopperyModel) -> HelperPhase {
        #if DEBUG
        switch OnboardingDebug.helper {
        case "approval": return .approval
        case "password": return .password
        case "silent": return .silent
        default: break
        }
        #endif
        switch (model.backgroundItems[.helper], model.helperHasPassword) {
        case (.requiresApproval?, _): return .approval
        case (.enabled?, nil): return .silent
        case (.enabled?, _?): return .password
        default: return .preparing
        }
    }

    /// Only Full Disk Access gives other apps' data: on macOS 27, and after a "Don't Allow" on macOS 26.
    func usesFullDiskAccess(_ model: HopperyModel) -> Bool {
        #if DEBUG
        if OnboardingDebug.appDataRefused { return true }
        #endif
        return model.appDataNeedsFullDiskAccess || model.appDataAccess == .notAllowed
    }

    /// This run's permission pages for `PermissionProgress`, while one of them shows; empty with only one, which
    /// needs no progress.
    func permissionProgress(_ model: HopperyModel) -> [PermissionProgress.Item] {
        let pages = steps.filter(\.isPermission)
        guard step.isPermission, pages.count > 1 else { return [] }
        return pages.map { page in
            let state: PermissionProgress.State =
                if isGranted(page, model: model) || allowedPages.contains(page) { .done }
                else if page == step { .current }
                else if page < step { .skipped }
                else { .upcoming }
            return PermissionProgress.Item(step: page, title: progressTitle(page, model: model), state: state)
        }
    }

    /// A permission page's short name: what System Settings calls the place, or what the page asks for.
    private func progressTitle(_ page: OnboardingStep, model: HopperyModel) -> String {
        switch page {
        case .password: String(localized: "Password", bundle: #bundle)
        case .appManagement: String(localized: "App Management", bundle: #bundle)
        case .appData:
            usesFullDiskAccess(model)
                ? String(localized: "Full Disk Access (step)", defaultValue: "Full Disk Access", bundle: #bundle,
                         comment: "Short name of the step in the progress bar; may be shorter than the pane’s name.")
                : String(localized: "App Data", bundle: #bundle)
        case .welcome, .mode, .setup: ""
        }
    }

    /// The footer accent button's action on an unfinished permission page; nil elsewhere, where it is Continue. Going
    /// without a permission is `alternative`, never this button, so always pressing it leads through every permission.
    func permissionAction(_ model: HopperyModel) -> PermissionAction? {
        guard step.isPermission, !isGranted(step, model: model), !cannotConfirm(step, model: model) else { return nil }
        switch step {
        case .password:
            switch helperPhase(model) {
            case .preparing: return PermissionAction(title: Self.openSystemSettings, isEnabled: false)
            case .approval: return PermissionAction(title: Self.openSystemSettings)
            case .password: return PermissionAction(title: String(localized: "Enter Password…", bundle: #bundle))
            case .silent: return nil
            }
        case .appManagement:
            return PermissionAction(title: Self.openSystemSettings)
        case .appData:
            if usesFullDiskAccess(model) { return PermissionAction(title: Self.openSystemSettings) }
            return PermissionAction(title: String(localized: "Allow Access…", bundle: #bundle),
                                    isEnabled: !isAskingForAppData)
        case .welcome, .mode, .setup:
            return nil
        }
    }

    private static var openSystemSettings: String {
        String(localized: "Open System Settings", bundle: #bundle)
    }

    func performPermissionAction(_ model: HopperyModel) {
        guard permissionAction(model)?.isEnabled == true else { return }
        switch step {
        case .password:
            if helperPhase(model) == .password {
                asksForPassword = true
            } else {
                markOpenedSettings(.password)
                model.openLoginItemsSettings()
            }
        case .appManagement:
            markOpenedSettings(.appManagement)
            model.openAppManagementSettings()
        case .appData:
            if usesFullDiskAccess(model) {
                markOpenedSettings(.appData)
                model.openFullDiskAccessSettings()
            } else {
                isAskingForAppData = true
                Task {
                    await model.refreshAppDataAccess(askIfNeeded: true)
                    isAskingForAppData = false
                    if model.appDataAccess == .cannotTell { hadNothingToAskAbout = true }
                }
            }
        case .welcome, .mode, .setup:
            break
        }
    }

    /// The way on without the page's permission, as one line above the footer: what going without it means and a
    /// text button that says what it does. Nil where there is nothing to go around.
    func alternative(_ model: HopperyModel) -> PermissionAlternative? {
        guard step.isPermission, !isGranted(step, model: model), !cannotConfirm(step, model: model) else { return nil }
        switch step {
        case .password:
            return PermissionAlternative(
                sentence: String(localized: "Would you rather type your password each time?", bundle: #bundle),
                button: String(localized: "Use Password Instead", bundle: #bundle), isEnabled: !isSwitchingToPassword
            )
        case .appManagement:
            return PermissionAlternative(
                sentence: String(localized: "Until you allow this, Hoppery can’t update or remove apps.",
                                 bundle: #bundle),
                button: String(localized: "Set Up Later", bundle: #bundle)
            )
        case .appData:
            return PermissionAlternative(
                sentence: String(localized: "Until you allow this, removing an app can leave files behind.",
                                 bundle: #bundle),
                button: String(localized: "Set Up Later", bundle: #bundle)
            )
        case .welcome, .mode, .setup:
            return nil
        }
    }

    func chooseAlternative(_ model: HopperyModel) {
        guard alternative(model)?.isEnabled == true else { return }
        if step == .password {
            Task { await usePassword(model) }
        } else {
            goForward(model)
        }
    }

    /// The last button waits until nothing is in flight on Setup.
    func canContinue(_ model: HopperyModel) -> Bool {
        switch step {
        case .setup: !isSetupBusy(model)
        case .welcome, .mode, .password, .appManagement, .appData: true
        }
    }

    // MARK: - Sources

    func isEnabled(_ kind: SourceKind, model: HopperyModel) -> Bool {
        model.source(kind.sourceID)?.isEnabled == true
    }

    // MARK: - Detection

    /// True while detection runs or a manager's state hasn't been determined yet.
    private func isChecking(_ kind: SourceKind, model: HopperyModel) -> Bool {
        isDetecting || model.managerStatus[kind] == nil || model.managerStatus[kind] == .unknown
    }

    /// Detects Homebrew and zerobrew once per run. A caller that arrives while detection runs waits for it.
    /// Runs in its own task, so leaving a step doesn't cancel it halfway.
    func detectIfNeeded(_ model: HopperyModel) async {
        guard !hasDetected else { return }
        if let detectionTask {
            await detectionTask.value
            return
        }
        let task = Task {
            isDetecting = true
            await model.refreshManagerStatus()
            isDetecting = false
            hasDetected = true
            detectionTask = nil
        }
        detectionTask = task
        await task.value
    }

    /// Detects again when the user comes back to the window (they may have installed a manager in Terminal).
    /// Quiet: the rows keep their state while it runs, and nothing runs during an install.
    func redetect(_ model: HopperyModel) async {
        guard hasDetected, !isDetecting, !isInstalling else { return }
        await model.refreshManagerStatus()
    }

    // MARK: - Setup

    /// The managers the Setup step lists: the turned-on ones, Homebrew first.
    func setupManagers(_ model: HopperyModel) -> [SourceKind] {
        [SourceKind.homebrew, .zerobrew].filter { isEnabled($0, model: model) }
    }

    /// With "Don't Ask for My Password", the managers' installs wait until Hoppery's helper runs, so they go through it
    /// and no password dialog appears. Nothing waits when the helper can't run in this copy (`unavailable`) or is
    /// allowed but doesn't answer.
    func waitsForHelper(_ model: HopperyModel) -> Bool {
        guard model.preferences.adminAccess == .helper else { return false }
        switch model.backgroundItems[.helper] {
        case .requiresApproval?, .notRegistered?, nil: return true
        case .enabled?, .unavailable?: return false
        }
    }

    /// Called whenever the Setup step appears, and again once the helper runs: waits for detection, then installs
    /// every turned-on manager that's missing and hasn't been tried in this run. Installs run one after another.
    func startSetup(_ model: HopperyModel) async {
        await detectIfNeeded(model)
        // From the password page on: earlier, nobody has said yet how administrator rights are given.
        guard step >= .password else { return }
        for kind in setupManagers(model) where !autoStarted.contains(kind) {
            switch rowState(for: kind, model: model) {
            case .missing:
                // Started once the helper runs (the user can still press Install, which asks for the password).
                guard !waitsForHelper(model) else { continue }
                autoStarted.insert(kind)
                install(kind, model: model)
            case .blocked:
                // Asked once here, like the installs start once; the row keeps a button for later.
                autoStarted.insert(kind)
                model.requestBlockerResolution(kind)
            case .checking, .installed, .waiting, .working, .failed:
                continue
            }
        }
    }

    func catalogState(_ model: HopperyModel) -> CatalogRowState {
        switch model.catalogPhase {
        case .loaded: .loaded
        case .failed(let message): .failed(message)
        case .loading: .loading
        case .idle: model.isRefreshingCatalog ? .loading : .waiting
        }
    }

    /// Something on the Setup step is still checking, installing or loading, or a manager waits for the helper to
    /// install it. The rows' Install buttons are the way on without the helper.
    private func isSetupBusy(_ model: HopperyModel) -> Bool {
        if isDetecting || isInstalling || !waitingInstalls.isEmpty { return true }
        if waitsForHelper(model), setupManagers(model).contains(where: { kind in
            guard !autoStarted.contains(kind), case .missing = rowState(for: kind, model: model) else { return false }
            return true
        }) { return true }
        let managersBusy = setupManagers(model).contains { kind in
            switch rowState(for: kind, model: model) {
            case .checking, .waiting, .working: true
            case .installed, .blocked, .missing, .failed: false
            }
        }
        if managersBusy { return true }
        switch catalogState(model) {
        case .waiting, .loading: return true
        case .loaded, .failed: return false
        }
    }

    // MARK: - Apps of another Mac

    /// The window can show another Mac's list of apps (the app passes a handler; previews don't).
    @ObservationIgnored var canOfferApps = false

    /// The other Mac's app list the last page offers once setup is complete on a first run
    /// (`HopperyModel.cloudListForOnboarding`). It gets its own card button, never the footer's, so pressing the
    /// bottom-right button can't start installing dozens of apps.
    func appsOffer(_ model: HopperyModel) -> MacAppList? {
        guard canOfferApps, step == .setup, !model.preferences.hasCompletedOnboarding, isSetupComplete(model)
        else { return nil }
        return model.cloudListForOnboarding
    }

    /// Finishes the onboarding. An offer the last page showed counts as made, whether it was taken or not: no sheet
    /// asks again afterwards.
    func complete(_ model: HopperyModel) {
        if appsOffer(model) != nil { model.markCloudListsOffered() }
        model.completeOnboarding()
    }

    /// Every turned-on manager is installed and the catalog is loaded. (The permissions have steps of their own
    /// before this one; one that was put off is asked for again where it's needed.)
    func isSetupComplete(_ model: HopperyModel) -> Bool {
        let managersReady = setupManagers(model).allSatisfy { kind in
            if case .installed = rowState(for: kind, model: model) { return true }
            return false
        }
        return managersReady && catalogState(model) == .loaded
    }

    /// True when the Setup step already started installing the manager on its own (it won't again after a cancel).
    func hasStartedOnItsOwn(_ kind: SourceKind) -> Bool {
        autoStarted.contains(kind)
    }

    /// True when this run installed the manager (the row then says "Installed at", not "Found at").
    func didInstall(_ kind: SourceKind) -> Bool {
        installOperations[kind]?.state == .succeeded
    }

    func rowState(for kind: SourceKind, model: HopperyModel) -> ManagerRowState {
        let status = model.managerStatus[kind]
        if let operation = installOperations[kind] {
            // A failed or cancelled run can still leave the manager in place (a post-install step failed, or Cancel
            // arrived just as the installer finished). What's on disk wins.
            if operation.isFinished, status?.isInstalled == true { return Self.installedState(status) }
            switch operation.state {
            case .queued, .running: return .working(operation)
            case .succeeded: return .installed(nil)
            case .failed(let message): return .failed(operation, message: message)
            case .cancelled: break
            }
        }
        if waitingInstalls.contains(kind) { return .waiting }
        if unavailableManagers.contains(kind) {
            return .failed(nil, message: Self.cannotInstall(kind))
        }
        if isChecking(kind, model: model) { return .checking }
        if status?.isInstalled == true { return Self.installedState(status) }
        return .missing
    }

    private static func cannotInstall(_ kind: SourceKind) -> String {
        String(localized: "Hoppery can’t install \(kind.displayName) on this Mac.", bundle: #bundle)
    }

    /// An installed manager: ready, or installed and blocked.
    private static func installedState(_ status: BackendStatus?) -> ManagerRowState {
        if let blocker = status?.blocker { return .blocked(blocker) }
        return .installed(status)
    }

    /// The operation whose output the details show: the running one, else the most recent.
    var detailsOperation: BrewOperation? {
        let operations = installOperations.values
        return operations.first { !$0.isFinished } ?? operations.max { $0.createdAt < $1.createdAt }
    }

    // MARK: - Installing

    /// Installs a manager. Installs run one after another, so at most one administrator prompt is on screen.
    func install(_ kind: SourceKind, model: HopperyModel) {
        if case .working = rowState(for: kind, model: model) { return }
        guard !waitingInstalls.contains(kind) else { return }
        installOperations[kind] = nil
        unavailableManagers.remove(kind)
        waitingInstalls.append(kind)
        guard installTask == nil else { return }
        isInstalling = true
        installTask = Task {
            await processQueue(model)
            installTask = nil
            isInstalling = false
        }
    }

    /// Takes a manager that hasn't started yet out of the queue.
    func cancelWaiting(_ kind: SourceKind) {
        waitingInstalls.removeAll { $0 == kind }
    }

    private func processQueue(_ model: HopperyModel) async {
        while let kind = waitingInstalls.first {
            waitingInstalls.removeFirst()
            guard let operation = model.installManager(kind) else {
                unavailableManagers.insert(kind)
                announce(Self.cannotInstall(kind))
                continue
            }
            installOperations[kind] = operation
            // `wait` includes the completion's status refresh.
            await model.wait(for: [operation])
            announceOutcome(of: kind, model: model)
        }
    }

    /// VoiceOver doesn't read the row changing, so say how the install ended.
    private func announceOutcome(of kind: SourceKind, model: HopperyModel) {
        switch rowState(for: kind, model: model) {
        case .installed:
            announce(String(localized: "\(kind.displayName) installed.", bundle: #bundle))
        case .failed(_, let message):
            announce("\(kind.displayName): \(message)")
        default:
            break
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
