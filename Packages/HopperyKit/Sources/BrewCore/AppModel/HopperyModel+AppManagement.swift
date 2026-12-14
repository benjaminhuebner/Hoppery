//
//  HopperyModel+AppManagement.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.10.26.
//

import Foundation

// MARK: - App Management

/// macOS's App Management permission, which Hoppery needs to update and remove apps (`AppManagementStatus`).
/// Checked when onboarding's Setup step and Settings → General show it, when the user comes back from System
/// Settings after opening it there, and set to "not allowed" when macOS refused an update or a removal. Never checked
/// over and over: while the permission is missing, every check makes macOS say so in a notification.
extension HopperyModel {
    /// Looks again, trying the apps Homebrew installed first.
    public func refreshAppManagement() async {
        let apps = installed.values.compactMap(\.appPath) + Array(externallyInstalled.values)
        let status = await services.system.appManagementStatus(trying: apps)
        // "Can't tell" says nothing new about a refusal macOS reported.
        if status == .cannotTell, appManagement == .notAllowed { return }
        appManagement = status
    }

    /// Opens System Settings → Privacy & Security → App Management, where the user turns Hoppery on.
    public func openAppManagementSettings() {
        Task { await services.system.openAppManagementSettings() }
    }

    /// Whether to ask for the permission outside onboarding (Updates page, Settings): macOS refused, or the last
    /// check found it missing.
    public var needsAppManagement: Bool {
        appManagement == .notAllowed
    }

    /// Only Full Disk Access gives other apps' data, and macOS never asks (macOS 27).
    public var appDataNeedsFullDiskAccess: Bool {
        services.system.appDataNeedsFullDiskAccess
    }

    /// Asks macOS whether Hoppery may read other apps' data. The first call makes macOS ask the user
    /// (`askIfNeeded`); later ones only look, unless nobody was asked yet. Where only Full Disk Access gives it,
    /// nothing asks, so it always looks.
    /// - Parameter askIfNeeded: false to look without making macOS ask (Settings before the user pressed Allow).
    public func refreshAppDataAccess(askIfNeeded: Bool) async {
        guard askIfNeeded || preferences.hasAskedForAppData || appDataNeedsFullDiskAccess else { return }
        let status = await services.system.appDataAccessStatus()
        switch status {
        case .allowed, .notAllowed:
            preferences.hasAskedForAppData = true
            preferences.appDataWasAllowed = status == .allowed
            appDataAccess = status
        case .cannotTell, .unknown:
            // Nothing to look at now. A refusal lasts; macOS asks again after an allowed launch.
            appDataAccess = preferences.appDataWasAllowed == false ? .notAllowed : status
        }
    }

    /// Opens System Settings → Privacy & Security → Full Disk Access (after a "Don't Allow", and on macOS 27, the
    /// only way).
    public func openFullDiskAccessSettings() {
        Task { await services.system.openFullDiskAccessSettings() }
    }
}
