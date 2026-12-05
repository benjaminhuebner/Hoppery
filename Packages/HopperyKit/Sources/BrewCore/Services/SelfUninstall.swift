//
//  SelfUninstall.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.11.26.
//

import Foundation

/// One step of removing Hoppery, in run order: what can fail or needs the helper first, what can't be undone last.
/// A failed step stops the uninstall.
public enum SelfUninstallStep: String, CaseIterable, Sendable, Hashable, Identifiable {
    /// HopperyAgent, the launch agent that updates while Hoppery is closed: unregistered.
    case updater
    /// The account passwords HopperyHelper keeps (`PrivilegedHelper.passwordKeychain`).
    case savedPassword
    /// The `pam_tid.so` line Hoppery added to `/etc/pam.d/sudo_local` (`TouchIDSudo`).
    case touchID
    /// HopperyHelper, the root daemon: unregistered.
    case helper
    /// Application Support (to the Trash), caches, preferences, saved window state (`HopperyFiles`).
    case userFiles
    /// Hoppery.app itself, which goes to the Trash. The app quits afterwards.
    case application

    public var id: String { rawValue }
}

/// Removes Hoppery from this Mac one step at a time, so the user sees each one and a failure stops the rest.
///
/// `LiveSelfUninstaller` does it for real (Release builds, `LiveSystemIntegration`). Debug builds and previews get
/// `UnavailableSelfUninstaller`, safe mode a simulation, tests a fake.
public protocol SelfUninstalling: Sendable {
    /// The steps this Mac needs, in the order they run (`SelfUninstallStep`). A step with nothing to remove (no
    /// Touch ID line of Hoppery's, a helper that was never registered) is left out.
    func plan() async -> [SelfUninstallStep]
    /// Does one step. Doing a step again, or one whose things are already gone, succeeds, so a failed uninstall can
    /// be tried again from the step that failed.
    func perform(_ step: SelfUninstallStep) async throws
}

/// Removes nothing: Debug builds (`NoSystemIntegration`) and previews. Every step fails with a message.
public struct UnavailableSelfUninstaller: SelfUninstalling {
    public init() {}
    public func plan() async -> [SelfUninstallStep] { SelfUninstallStep.allCases }
    public func perform(_ step: SelfUninstallStep) async throws {
        throw BrewError.unsupported(String(localized: "This test copy of Hoppery doesn’t remove anything.",
                                           bundle: #bundle))
    }
}
