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

/// Which page the onboarding is on, and what a relaunch in the middle carries on with.
@MainActor
@Suite("Onboarding: carrying on after a relaunch")
struct OnboardingResumeTests {
    @Test func aRunWritesWhereItIsAndTheNextLaunchCarriesOnThere() {
        let model = HopperyModel.previewFirstLaunch()
        let preferences = model.preferences
        let flow = OnboardingFlow(resuming: preferences)
        #expect(flow.step == .welcome && preferences.onboardingResumeStep == nil)

        flow.goForward(model)
        #expect(flow.step == .mode)
        #expect(preferences.onboardingResumeStep == OnboardingStep.mode.rawValue)
        #expect(preferences.onboardingResumePlan == flow.steps.map(\.rawValue))
        while flow.step != .appManagement { flow.goForward(model) }

        // Hoppery is quit here (macOS's "Quit & Reopen" once App Management is turned on) and opened again.
        let reopened = OnboardingFlow(resuming: preferences)
        #expect(reopened.step == .appManagement)
        #expect(reopened.steps == flow.steps, "the same pages, so the dots and Back are as before")
        #expect(reopened.openedSettings == [.appManagement], "the page knows the user has been to System Settings")
        #expect(!reopened.isFirstStep)
        reopened.goBack()
        #expect(reopened.step == flow.steps[flow.steps.firstIndex(of: .appManagement)! - 1])
    }

    @Test func aSavedPageWithoutAUsableListOfPagesGetsEveryPage() {
        let preferences = Preferences.inMemory()
        preferences.onboardingResumeStep = OnboardingStep.appData.rawValue
        for plan in [[], [0, 1, 5], [5, 4, 3, 2, 1, 0], [1, 4, 5], [0, 4, 99]] {
            preferences.onboardingResumePlan = plan
            let flow = OnboardingFlow(resuming: preferences)
            #expect(flow.step == .appData)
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
}

@MainActor
@Suite("Onboarding: the sheet's height")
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

/// The last page offers the apps of the user's other Mac, once.
@MainActor
@Suite("Onboarding: apps of another Mac")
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
