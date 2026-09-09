//
//  HopperyApp.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 04.07.26.
//

import BrewCore
import BrewDesign
import FeatureLibrary
import FeatureOnboarding
import FeatureSettings
import SwiftUI

@main
struct HopperyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: HopperyModel
    @State private var navigation = AppNavigation()
    /// The app list being saved or opened (File menu, a `.hoppery` file opened in Finder).
    @State private var appLists = AppListTransfer()

    init() {
        let model = HopperyModel(services: .live(), preferences: Preferences())
        _model = State(initialValue: model)
        AppDelegate.model = model
        // For a view that SwiftUI draws while its host has no environment (`EnvironmentModel`).
        EnvironmentModel.appModel = model
    }

    var body: some Scene {
        Window("Hoppery", id: AppWindow.main) {
            StoreWindowContent()
                .environment(model)
                .environment(navigation)
                .environment(appLists)
        }
        .defaultSize(width: 1240, height: 820)
        // A list of apps (`.hoppery`, a document type in Info.plist) opened in Finder comes to this window, which
        // shows it (`RootView`'s `onOpenURL`), never to a second window.
        .handlesExternalEvents(matching: ["*"])
        // The store window always opens at launch and from the Dock icon, also when the saved state says no window
        // was open (a single-window app has nothing else to show).
        .defaultLaunchBehavior(.presented)
        .commands { HopperyCommands(model: model, navigation: navigation, appLists: appLists) }

        // Every operation's phases, commands and output. At 560 pt the list column (at least 220 pt) leaves the
        // detail room for its buttons.
        //
        // No `.keyboardShortcut` and no menu item of the scene's own; ⌥⌘L is a command (`HopperyCommands`). On
        // macOS 26 a scene shortcut made SwiftUI's scene-graph updates recurse until the main thread's stack
        // overflowed while the window was restored at login.
        Window("Activity Log", id: AppWindow.activityLog) {
            ActivityLogView()
                .environment(model)
                .frame(minWidth: 560, minHeight: 360)
        }
        .defaultSize(width: 720, height: 600)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .handlesExternalEvents(matching: [])
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// The store window's content with its minimum size.
///
/// A view of its own so that the scenes don't depend on the model: read in `HopperyApp.body`, every change of the
/// onboarding state made SwiftUI rebuild all scenes.
private struct StoreWindowContent: View {
    @EnvironmentModel private var model

    var body: some View {
        RootView()
            // Until the onboarding is done the window must fit its sheet under the toolbar.
            .frame(minWidth: 940, minHeight: needsOnboardingRoom ? OnboardingView.windowHeight : 600)
    }

    private var needsOnboardingRoom: Bool {
        #if DEBUG
        if LaunchOptions.showsOnboarding { return true }
        #endif
        return !model.preferences.hasCompletedOnboarding || model.isOnboardingRequested
    }
}

enum AppWindow {
    static let main = "main"
    static let activityLog = "activity-log"
}

