//
//  PermissionPages.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// The pages that ask macOS for something, one each, all laid out the same way: title, a lead of at most two lines,
// a picture of what the user will see (System Settings or macOS's question) and one line saying what to do there.
// The page's step itself is the footer's accent button (`OnboardingFlow.permissionAction`); going without is a line
// above the footer with a text button (`OnboardingFlow.alternative`). When the permission is in place, a quiet
// "Allowed" line takes the caption's place, the picture shows its switch on, and the page moves on by itself.
// Anything put off can be done later in Settings → Permissions.

// MARK: - No password

/// "Install Apps Without Your Password" as two numbered steps, only the current one open: allow Hoppery's helper in
/// System Settings → Login Items & Extensions, then enter the password once. Homebrew installs right after
/// (`OnboardingFlow.startSetup`), through the helper, so no password dialog appears. The footer's "Use Password
/// Instead" switches to asking for the password and lets Homebrew start now.
struct PasswordStep: View {
    let flow: OnboardingFlow

    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        @Bindable var flow = flow
        let granted = flow.isGranted(.password, model: model)
        let usesHelper = model.preferences.adminAccess == .helper
        let phase = flow.helperPhase(model)

        VStack(alignment: .leading, spacing: 0) {
            StepHeader(
                "Install Apps Without Your Password",
                lead: "Allow Hoppery’s helper once, and apps install and update without asking for your password."
            )

            VStack(alignment: .leading, spacing: 0) {
                if granted, !usesHelper {
                    // "Use Password Instead": the steps no longer apply.
                    GrantedLabel(text: "Hoppery asks for your password when an app needs it.")
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        PermissionStepRow(
                            number: 1,
                            title: "Allow Hoppery in System Settings",
                            state: granted || phase == .password || phase == .silent ? .done : .current
                        ) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                                SystemSettingsPicture(pane: "Login Items & Extensions",
                                                      section: SystemSettingsPicture.backgroundSection)
                                if phase == .approval {
                                    PermissionCaption("Turn on Hoppery there, then come back here.")
                                } else {
                                    PreparingLabel(text: "Getting ready…")
                                }
                            }
                        }
                        PermissionStepRow(
                            number: 2,
                            title: "Enter your Mac password once",
                            state: granted ? .done : phase == .password || phase == .silent ? .current : .upcoming
                        ) {
                            if phase == .silent {
                                NoteLine(
                                    text: "The helper isn’t responding. You can set it up later in Settings → Permissions.",
                                    systemImage: "exclamationmark.triangle.fill",
                                    isWarning: true
                                )
                            } else {
                                PermissionCaption("Kept in this Mac’s keychain, for Hoppery’s helper only.")
                            }
                        }
                    }
                    if granted {
                        // Quiet: the checks already say it's done, so this reads as a status line.
                        GrantedLabel(text: "Allowed. Hoppery won’t ask for your password.", isQuiet: true)
                            .padding(.leading, OnboardingMetrics.stepContentInset)
                            .padding(.top, Theme.Spacing.xs)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.top, OnboardingMetrics.groupTop)

            if let failure = flow.passwordFailure {
                NoteLine(text: failure, systemImage: "exclamationmark.triangle.fill", isWarning: true)
                    .padding(.top, Theme.Spacing.l)
            }
        }
        .brewAnimation(Theme.Motion.smooth, value: granted)
        .brewAnimation(Theme.Motion.smooth, value: phase)
        .brewAnimation(Theme.Motion.smooth, value: flow.passwordFailure)
        .sheet(isPresented: $flow.asksForPassword) { AdminPasswordSheet() }
        .task {
            let status = model.backgroundItems[.helper]
            if model.preferences.adminAccess == .helper, status != .enabled, status != .unavailable {
                await model.registerHelper()
            }
        }
        .onChange(of: appearsActive) { _, active in
            // The user may have just allowed the helper in System Settings.
            if active { Task { await model.refreshBackgroundItems() } }
        }
        .onChange(of: granted) { _, now in
            guard now else { return }
            // Homebrew can install without a password now.
            Task { await flow.startSetup(model) }
            flow.advanceAfterGrant(from: .password, model: model)
        }
    }
}

// MARK: - App Management

/// "Let Hoppery Update and Remove Apps": macOS's App Management permission. Looked at again when the user comes
/// back from System Settings (never in a loop: while it's missing, every check makes macOS post a notification).
struct AppManagementStep: View {
    let flow: OnboardingFlow

    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let granted = flow.isGranted(.appManagement, model: model)
        let openedSettings = flow.openedSettings.contains(.appManagement)
        let cannotConfirm = flow.cannotConfirm(.appManagement, model: model)

        VStack(alignment: .leading, spacing: 0) {
            StepHeader(
                "Let Hoppery Update and Remove Apps",
                lead: "macOS only lets Hoppery update and remove other apps after you allow it once."
            )

            SystemSettingsPicture(pane: "App Management", listButtons: true, isGranted: granted)
                .padding(.top, OnboardingMetrics.groupTop)

            Group {
                if granted {
                    GrantedLabel(text: "Allowed. Hoppery can update and remove your apps.")
                } else if cannotConfirm {
                    // A new Mac has no app Hoppery could try this on: nothing more to learn here.
                    GrantedLabel(text: "Hoppery can’t check this on a new Mac. If you turned it on, continue.",
                                 systemImage: "info.circle")
                } else {
                    PermissionCaption(openedSettings
                        ? "Turn on Hoppery. If it’s not in the list, click + and choose Hoppery."
                        : "Turn on Hoppery there. If macOS offers Quit\u{00A0}&\u{00A0}Reopen, choose it: setup continues here.")
                }
            }
            .padding(.top, Theme.Spacing.l)
        }
        .brewAnimation(Theme.Motion.smooth, value: granted)
        .brewAnimation(Theme.Motion.fade, value: openedSettings)
        .brewAnimation(Theme.Motion.fade, value: cannotConfirm)
        .task {
            if model.appManagement == .unknown { await model.refreshAppManagement() }
        }
        .onChange(of: appearsActive) { _, active in
            guard active, openedSettings, model.appManagement != .allowed else { return }
            Task { await model.refreshAppManagement() }
        }
        .onChange(of: granted) { _, now in
            if now { flow.advanceAfterGrant(from: .appManagement, model: model) }
        }
    }
}

// MARK: - App data

/// "Remove Apps Completely": whether Hoppery may read other apps' data, so a removal takes the files an app leaves
/// behind along. "Allow Access…" brings up macOS's own question here, instead of in the middle of the first removal;
/// the picture shows that question. After a "Don't Allow", only Full Disk Access gives it.
struct AppDataStep: View {
    let flow: OnboardingFlow

    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let granted = flow.isGranted(.appData, model: model)
        let refused = !granted && flow.isAppDataRefused(model)
        let isAsking = flow.isAskingForAppData

        VStack(alignment: .leading, spacing: 0) {
            StepHeader(
                "Remove Apps Completely",
                lead: "When you remove an app, Hoppery can also move the files it leaves behind to the Trash."
            )

            Group {
                if refused {
                    SystemSettingsPicture(pane: "Full Disk Access", listButtons: true)
                } else {
                    MacAlertPicture(isGranted: granted)
                }
            }
            .padding(.top, OnboardingMetrics.groupTop)

            Group {
                if granted {
                    if model.appDataAccess == .allowed {
                        GrantedLabel(text: "Allowed. Removing an app also removes its leftover files.")
                    } else {
                        // Asked, but there is nothing to look at yet: macOS asks again at the first removal.
                        GrantedLabel(text: "macOS will ask the first time you remove an app.", systemImage: "info.circle")
                    }
                } else if refused {
                    PermissionCaption("You turned this off before. Turn on Hoppery in Full Disk Access instead.")
                } else {
                    PermissionCaption(isAsking ? "Click Allow in the message from macOS." : "macOS asks once. Click Allow.")
                }
            }
            .padding(.top, Theme.Spacing.l)
        }
        .brewAnimation(Theme.Motion.smooth, value: granted)
        .brewAnimation(Theme.Motion.smooth, value: model.appDataAccess)
        .brewAnimation(Theme.Motion.fade, value: isAsking)
        .task {
            // Asked before: look again without asking (macOS may still ask here when it has no answer on record,
            // which is the right page for it). Already allowed: the page says so and moves on.
            await model.refreshAppDataAccess(askIfNeeded: false)
        }
        .onChange(of: appearsActive) { _, active in
            guard active, flow.openedSettings.contains(.appData) else { return }
            Task { await model.refreshAppDataAccess(askIfNeeded: false) }
        }
        .onChange(of: granted) { _, now in
            // Only "Allowed" moves on by itself. "macOS will ask the first time you remove an app." (a new Mac,
            // nothing to ask about yet) is a sentence to read: the page stays, and the footer's button is Continue.
            if now, model.appDataAccess == .allowed { flow.advanceAfterGrant(from: .appData, model: model) }
        }
    }
}
