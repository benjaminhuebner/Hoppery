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
                Text("When an app needs your password")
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
        .sheet(isPresented: $asksForPassword) { AdminPasswordSheet() }
        .task { await model.refreshBackgroundItems() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The helper may have just been allowed in System Settings.
            Task { await model.refreshBackgroundItems() }
        }
    }

    private func explanation(for mode: AdminAccess) -> String {
        switch mode {
        case .helper: "Hoppery’s helper does it, also while Hoppery is closed."
        case .touchID, .password: "Some updates then wait until you open Hoppery."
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
                Button("Open System Settings") { model.openLoginItemsSettings() }
            case (.notRegistered?, _):
                Button("Set Up") { Task { await model.registerHelper() } }
            case (.enabled?, false?):
                Button("Enter Password…") { asksForPassword = true }
            case (.enabled?, true?):
                Button("Change Password…") { asksForPassword = true }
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
        case (.enabled?, true?): "Ready"
        case (.enabled?, false?): "Enter your password once"
        case (.enabled?, nil): "The helper doesn’t answer"
        case (.requiresApproval?, _): "Allow Hoppery in System Settings"
        case (.unavailable?, _): "Not available in this copy"
        default: "Not set up"
        }
    }

    private func detail(_ status: BackgroundItemStatus?) -> String? {
        switch (status, model.helperHasPassword) {
        case (.enabled?, true?): nil
        case (.enabled?, false?): "The helper keeps it where only macOS can read it."
        case (.enabled?, nil): "Turn Hoppery off and on in Login Items & Extensions."
        case (.requiresApproval?, _): "Turn it on in Login Items & Extensions."
        case (.unavailable?, _): "Hoppery asks for your password instead."
        default: "Hoppery asks for your password until then."
        }
    }
}
