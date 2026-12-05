//
//  AdminAccessSection.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.10.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// What happens when a step needs the administrator password: Hoppery's helper (the default), Touch ID, or the
/// password dialog; for the helper, its state and what is left to set it up.
struct AdminAccessSection: View {
    @EnvironmentModel private var model
    @State private var isSwitching = false
    @State private var failure: String?
    @State private var asksForPassword = false

    var body: some View {
        let mode = model.preferences.adminAccess

        Section {
            Picker(selection: Binding(get: { model.preferences.adminAccess }, set: switchTo)) {
                Text(AdminAccess.helper.title).tag(AdminAccess.helper)
                Text(AdminAccess.touchID.title).tag(AdminAccess.touchID)
                    .selectionDisabled(!TouchIDSudo.isAvailable && mode != .touchID)
                Text(AdminAccess.password.title).tag(AdminAccess.password)
            } label: {
                Text("When an app needs your password", bundle: #bundle)
                Text(explanation(for: mode))
            }
            .pickerStyle(.radioGroup)
            .disabled(isSwitching)

            if mode == .helper {
                HelperStatusRow(asksForPassword: $asksForPassword)
            }
            if let failure {
                InlineNotice(failure, style: .error)
            }
        }
        .adminPasswordPrompt(isPresented: $asksForPassword)
        .task { await model.refreshBackgroundItems() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The helper may have just been allowed in System Settings.
            Task { await model.refreshBackgroundItems() }
        }
    }

    private func explanation(for mode: AdminAccess) -> String {
        switch mode {
        case .helper: String(localized: "Hoppery’s helper does it, also while Hoppery is closed.", bundle: #bundle)
        case .touchID, .password: String(localized: "Some updates then wait until you open Hoppery.", bundle: #bundle)
        }
    }

    private func switchTo(_ mode: AdminAccess) {
        guard mode != model.preferences.adminAccess, !isSwitching else { return }
        isSwitching = true
        failure = nil
        Task {
            do {
                try await model.setAdminAccess(mode)
                if mode == .helper, model.backgroundItems[.helper] == .requiresApproval {
                    model.openLoginItemsSettings()
                }
            } catch let error where !error.isCancellation {
                failure = error.brewMessage
            } catch {}
            isSwitching = false
        }
    }
}

/// The helper's state and, unless it's ready, what to do, with the button that does it.
private struct HelperStatusRow: View {
    @Binding var asksForPassword: Bool

    @EnvironmentModel private var model

    var body: some View {
        let status = model.backgroundItems[.helper]
        LabeledContent {
            switch (status, model.helperHasPassword) {
            case (.requiresApproval?, _), (.enabled?, nil):
                Button(localized("Open System Settings")) { model.openLoginItemsSettings() }
            case (.notRegistered?, _):
                Button(localized("Set Up")) { Task { await model.registerHelper() } }
            case (.enabled?, false?):
                Button(localized("Enter Password…")) { asksForPassword = true }
            case (.enabled?, true?):
                Button(localized("Change Password…")) { asksForPassword = true }
            default:
                EmptyView()
            }
        } label: {
            Label {
                Text(title(status))
                if let detail = detail(status) {
                    Text(detail)
                }
            } icon: {
                Image(systemName: isReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(.brewTextSecondary)
            }
        }
    }

    private var isReady: Bool {
        model.backgroundItems[.helper] == .enabled && model.helperHasPassword == true
    }

    private func title(_ status: BackgroundItemStatus?) -> String {
        switch (status, model.helperHasPassword) {
        case (.enabled?, true?): String(localized: "Ready", bundle: #bundle)
        case (.enabled?, false?): String(localized: "Enter your password once", bundle: #bundle)
        case (.enabled?, nil): String(localized: "The helper isn’t responding", bundle: #bundle)
        case (.requiresApproval?, _): String(localized: "Allow Hoppery in System Settings", bundle: #bundle)
        case (.unavailable?, _): String(localized: "Not available in this copy", bundle: #bundle)
        default: String(localized: "Not set up", bundle: #bundle)
        }
    }

    private func detail(_ status: BackgroundItemStatus?) -> String? {
        switch (status, model.helperHasPassword) {
        case (.enabled?, true?): nil
        case (.enabled?, false?): String(localized: "The helper keeps it where only macOS can read it.", bundle: #bundle)
        case (.enabled?, nil): String(localized: "Turn Hoppery off and on in Login Items & Extensions.", bundle: #bundle)
        case (.requiresApproval?, _): String(localized: "Turn it on in Login Items & Extensions.", bundle: #bundle)
        case (.unavailable?, _): String(localized: "Hoppery asks for your password instead.", bundle: #bundle)
        default: String(localized: "Hoppery asks for your password until then.", bundle: #bundle)
        }
    }
}
