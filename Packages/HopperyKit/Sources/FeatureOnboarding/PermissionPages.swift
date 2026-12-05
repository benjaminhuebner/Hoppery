//
//  PermissionPages.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// The permission pages, laid out alike: title, a short lead, a picture of what the user will see and one line on what
// to do. The step itself is the footer's accent button; once granted, a large green check with what is on now and
// what comes next takes the picture's place for a moment (`PermissionSuccess`), then the next page opens.

/// The captions the App Management and Full Disk Access pages share.
private enum PermissionText {
    static var turnOnOrAdd: String {
        String(localized: "Turn on Hoppery. If it’s not in the list, click + and choose Hoppery.", bundle: #bundle)
    }

    static var turnOnThere: String {
        String(localized: "Turn on Hoppery there. If macOS offers Quit\u{00A0}&\u{00A0}Reopen, choose it: setup continues here.",
               bundle: #bundle)
    }
}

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
                String(localized: "Install Apps Without Your Password", bundle: #bundle),
                lead: String(localized: "Allow Hoppery’s helper once, and apps install and update without asking for your password.",
                             bundle: #bundle)
            )

            VStack(alignment: .leading, spacing: 0) {
                if granted, !usesHelper {
                    // "Use Password Instead": the steps no longer apply.
                    GrantedLabel(text: String(localized: "Hoppery asks for your password when an app needs it.",
                                              bundle: #bundle))
                } else if granted {
                    PermissionSuccess(title: String(localized: "Hoppery’s helper is ready", bundle: #bundle),
                                      detail: String(localized: "Apps install and update without asking for your password.",
                                                     bundle: #bundle),
                                      next: flow.nextAfter(.password, model: model))
                        .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        PermissionStepRow(
                            number: 1,
                            title: String(localized: "Allow Hoppery in System Settings", bundle: #bundle),
                            state: granted || phase == .password || phase == .silent ? .done : .current
                        ) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                                SystemSettingsPicture(pane: SystemSettingsPicture.loginItemsPane,
                                                      section: SystemSettingsPicture.backgroundSection)
                                if phase == .approval {
                                    PermissionCaption(String(localized: "Turn on Hoppery there, then come back here.",
                                                             bundle: #bundle))
                                } else {
                                    PreparingLabel(text: String(localized: "Getting ready…", bundle: #bundle))
                                }
                            }
                        }
                        PermissionStepRow(
                            number: 2,
                            title: String(localized: "Confirm with your Mac password", bundle: #bundle),
                            state: granted ? .done : phase == .password || phase == .silent ? .current : .upcoming
                        ) {
                            if phase == .silent {
                                NoteLine(
                                    text: String(localized: "The helper isn’t responding. You can set it up later in Settings → Permissions.",
                                                 bundle: #bundle),
                                    systemImage: "exclamationmark.triangle.fill",
                                    isWarning: true
                                )
                            } else {
                                PermissionCaption(String(localized: "The one you log in with. Kept in this Mac’s keychain, for Hoppery’s helper only.",
                                                         bundle: #bundle))
                            }
                        }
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
        .adminPasswordPrompt(isPresented: $flow.asksForPassword)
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
        .onChange(of: granted, initial: true) { _, now in
            if now { flow.permissionAllowed(.password, model: model) }
        }
        .onChange(of: granted) { _, now in
            guard now else { return }
            // Homebrew can install without a password now.
            Task { await flow.startSetup(model) }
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
                String(localized: "Let Hoppery Update and Remove Apps", bundle: #bundle),
                lead: String(localized: "macOS only lets Hoppery update and remove other apps after you allow it once.",
                             bundle: #bundle)
            )

            Group {
                if granted {
                    PermissionSuccess(title: String(localized: "App Management is on", bundle: #bundle),
                                      detail: String(localized: "Hoppery can update and remove your apps.",
                                                     bundle: #bundle),
                                      next: flow.nextAfter(.appManagement, model: model))
                        .transition(.opacity)
                } else {
                    SystemSettingsPicture(pane: String(localized: "App Management", bundle: #bundle), listButtons: true,
                                          isGranted: granted)
                }
            }
            .padding(.top, OnboardingMetrics.groupTop)

            Group {
                if granted {
                    EmptyView()
                } else if cannotConfirm {
                    // A new Mac has no app Hoppery could try this on: nothing more to learn here.
                    GrantedLabel(text: String(localized: "Hoppery can’t check this on a new Mac. If you turned it on, continue.",
                                              bundle: #bundle),
                                 systemImage: "info.circle")
                } else {
                    PermissionCaption(openedSettings ? PermissionText.turnOnOrAdd : PermissionText.turnOnThere)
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
        .onChange(of: granted, initial: true) { _, now in
            if now { flow.permissionAllowed(.appManagement, model: model) }
        }
    }
}

// MARK: - App data

/// "Remove Apps Completely": whether Hoppery may read other apps' data, so a removal takes the files an app leaves
/// behind along. On macOS 26 "Allow Access…" brings up macOS's own question here, instead of in the middle of the first
/// removal; the picture shows that question. After a "Don't Allow", and always on macOS 27, only Full Disk Access gives
/// it: the picture shows that list, where Hoppery already is (`AppDataAccessProbe.fullDiskAccessPaths`).
struct AppDataStep: View {
    let flow: OnboardingFlow

    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let granted = flow.isGranted(.appData, model: model)
        let fullDiskAccess = flow.usesFullDiskAccess(model)
        let openedSettings = flow.openedSettings.contains(.appData)
        let isAsking = flow.isAskingForAppData

        VStack(alignment: .leading, spacing: 0) {
            StepHeader(
                String(localized: "Remove Apps Completely", bundle: #bundle),
                lead: String(localized: "When you remove an app, Hoppery can also move the files it leaves behind to the Trash.",
                             bundle: #bundle)
            )

            Group {
                if granted, model.appDataAccess == .allowed {
                    PermissionSuccess(title: fullDiskAccess || model.appDataNeedsFullDiskAccess
                                          ? String(localized: "Full Disk Access is on", bundle: #bundle)
                                          : String(localized: "Hoppery can remove app data", bundle: #bundle),
                                      detail: String(localized: "Removing an app also moves the files it leaves behind to the Trash.",
                                                     bundle: #bundle),
                                      next: flow.nextAfter(.appData, model: model))
                        .transition(.opacity)
                } else if fullDiskAccess {
                    SystemSettingsPicture(pane: String(localized: "Full Disk Access", bundle: #bundle),
                                          listButtons: true, isGranted: granted)
                } else {
                    MacAlertPicture(isGranted: granted)
                }
            }
            .padding(.top, OnboardingMetrics.groupTop)

            Group {
                if granted {
                    if model.appDataAccess == .allowed {
                        EmptyView()
                    } else {
                        // Asked, but there is nothing to look at yet: macOS asks again at the first removal.
                        GrantedLabel(text: String(localized: "macOS will ask the first time you remove an app.",
                                                  bundle: #bundle),
                                     systemImage: "info.circle")
                    }
                } else if model.appDataNeedsFullDiskAccess {
                    PermissionCaption(openedSettings ? PermissionText.turnOnOrAdd : PermissionText.turnOnThere)
                } else if fullDiskAccess {
                    PermissionCaption(String(localized: "You turned this off before. Turn on Hoppery in Full Disk Access instead, or add it with +.",
                                             bundle: #bundle))
                } else {
                    PermissionCaption(isAsking
                        ? String(localized: "Click Allow in the message from macOS.", bundle: #bundle)
                        : String(localized: "macOS asks once. Click Allow.", bundle: #bundle))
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
        .onChange(of: granted, initial: true) { _, now in
            // "macOS will ask the first time you remove an app" (a new Mac) is a sentence to read: no success, the
            // page stays.
            guard now else { return }
            if model.appDataAccess == .allowed {
                flow.permissionAllowed(.appData, model: model)
            } else {
                flow.noteAllowed(.appData)
            }
        }
    }
}
