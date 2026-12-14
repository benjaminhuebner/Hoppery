//
//  AppManagementSection.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Whether macOS lets Hoppery change other apps (App Management) and remove their data, with a way to System
/// Settings while it doesn't. Checked again when the window becomes active after System Settings.
struct AppManagementSection: View {
    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive
    @State private var openedSettings = false

    var body: some View {
        let status = model.appManagement
        Section(localized("Access to Other Apps")) {
            LabeledContent {
                switch status {
                case .unknown:
                    ProgressView()
                        .controlSize(.small)
                case .allowed:
                    AllowedLabel()
                case .notAllowed, .cannotTell:
                    Button(localized("Open System Settings")) {
                        openedSettings = true
                        model.openAppManagementSettings()
                    }
                }
            } label: {
                Text("Update and remove apps", bundle: #bundle)
                if let detail = detail(status) {
                    Text(detail)
                }
            }
            AppDataRow()
        }
        .task {
            if model.appManagement != .allowed { await model.refreshAppManagement() }
        }
        .onChange(of: appearsActive) { _, active in
            guard active, openedSettings, model.appManagement != .allowed else { return }
            Task { await model.refreshAppManagement() }
        }
    }

    /// When macOS can't tell, Hoppery may be missing from the list there, so the line says to add it with +. It
    /// leaves out "Privacy & Security →" there to fit on one line beside the button.
    private func detail(_ status: AppManagementStatus) -> String? {
        switch status {
        case .unknown, .allowed:
            nil
        case .notAllowed:
            String(localized: "Turn on Hoppery in Privacy & Security → App Management.", bundle: #bundle)
        case .cannotTell:
            String(localized: "Turn on Hoppery in App Management, or add it with +.", bundle: #bundle)
        }
    }
}

/// A state, not an action: secondary, not tinted.
private struct AllowedLabel: View {
    var body: some View {
        Label(localized("Allowed"), systemImage: "checkmark.circle.fill")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.brewTextSecondary)
    }
}

/// Whether Hoppery may read other apps' data for a clean removal (`AppDataAccessProbe`): "Allow…" until macOS was
/// asked, then the way to Full Disk Access while it isn't allowed. On macOS 27 nothing asks: only Full Disk Access.
private struct AppDataRow: View {
    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive
    @State private var openedSettings = false
    /// Allow… was pressed but macOS had nothing to ask about: no other app keeps data on this Mac yet.
    @State private var hadNothingToAskAbout = false

    var body: some View {
        LabeledContent {
            switch model.appDataAccess {
            case .allowed:
                AllowedLabel()
            case .notAllowed:
                openSettingsButton
            case .unknown, .cannotTell:
                if showsFullDiskAccessStep {
                    openSettingsButton
                } else if !model.preferences.hasAskedForAppData {
                    Button(localized("Allow…")) {
                        Task {
                            await model.refreshAppDataAccess(askIfNeeded: true)
                            hadNothingToAskAbout = model.appDataAccess == .cannotTell
                        }
                    }
                }
            }
        } label: {
            Text("Remove app data", bundle: #bundle)
            if let detail {
                Text(detail)
            }
        }
        .task { await model.refreshAppDataAccess(askIfNeeded: false) }
        .onChange(of: appearsActive) { _, active in
            guard active, openedSettings else { return }
            Task { await model.refreshAppDataAccess(askIfNeeded: false) }
        }
    }

    /// Only Full Disk Access gives it now: always on macOS 27, and after a refusal, which macOS keeps. An allowed
    /// answer lasts until Hoppery quits, so with nothing to look at, macOS asks again at the next removal.
    private var showsFullDiskAccessStep: Bool {
        model.appDataNeedsFullDiskAccess
            || (model.preferences.hasAskedForAppData && model.preferences.appDataWasAllowed != true)
    }

    private var openSettingsButton: some View {
        Button(localized("Open System Settings")) {
            openedSettings = true
            model.openFullDiskAccessSettings()
        }
    }

    private var detail: String? {
        switch model.appDataAccess {
        case .allowed:
            nil
        case .notAllowed:
            Self.fullDiskAccessStep
        case .unknown, .cannotTell:
            if showsFullDiskAccessStep {
                Self.fullDiskAccessStep
            } else if model.preferences.hasAskedForAppData {
                String(localized: "No other app keeps data on this Mac right now. macOS will ask again the next time you remove an app.",
                       bundle: #bundle)
            } else if hadNothingToAskAbout {
                String(localized: "No other app keeps data on this Mac yet. macOS will ask the first time you remove an app.",
                       bundle: #bundle)
            } else {
                String(localized: "So an app’s settings and caches can go to the Trash with it.", bundle: #bundle)
            }
        }
    }

    /// Full Disk Access lists Hoppery once it has looked for it (`AppDataAccessProbe`), else it is added with +.
    private static var fullDiskAccessStep: String {
        String(localized: "Turn on Hoppery in Privacy & Security → Full Disk Access, or add it with +.",
               bundle: #bundle)
    }
}
