//
//  AdminAccess.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import Foundation
import Synchronization

/// How Hoppery gets administrator rights for the steps that need them: installer packages, Homebrew's `sudo`
/// (pkg casks, removing system files), Hoppery's own installs into protected folders.
public enum AdminAccess: String, Codable, Sendable, CaseIterable, Identifiable {
    /// The helper (a launchd daemon allowed once in System Settings) runs those steps, and answers Homebrew's `sudo`
    /// with the password it keeps in the System keychain.
    case helper
    /// sudo accepts Touch ID (`/etc/pam.d/sudo_local`); macOS's own password dialogs offer Touch ID anyway.
    case touchID
    /// The password dialog every time.
    case password

    public var id: String { rawValue }

    /// The option's name in Settings → Permissions ("When an app needs your password").
    public var title: String {
        switch self {
        case .helper: String(localized: "Don’t ask me", bundle: #bundle,
                             comment: "Option for when an app needs the administrator password: the helper answers.")
        case .touchID: String(localized: "Ask with Touch ID", bundle: #bundle,
                              comment: "Option for when an app needs the administrator password.")
        case .password: String(localized: "Ask for my password", bundle: #bundle,
                               comment: "Option for when an app needs the administrator password.")
        }
    }
}

/// The process-wide state the shell layer reads: `AdminRunner` and the askpass choice for Homebrew's `sudo`.
/// The model keeps it current (`HopperyModel.refreshPrivilegedAccess`).
public enum PrivilegedAccess {
    struct State: Sendable {
        var mode: AdminAccess = .password
        var helperIsRunning = false
        var helperHasPassword = false
        /// False in HopperyAgent: no password dialog may appear while the app is closed.
        var isInteractive = true
    }

    private static let state = Mutex(State())

    /// - Parameters:
    ///   - helperIsRunning: the helper is allowed in System Settings and answers.
    ///   - helperHasPassword: it keeps a password for this account, so `sudo` can run without asking.
    public static func configure(mode: AdminAccess, helperIsRunning: Bool, helperHasPassword: Bool) {
        state.withLock {
            $0.mode = mode
            $0.helperIsRunning = helperIsRunning
            $0.helperHasPassword = helperHasPassword
        }
    }

    /// HopperyAgent calls this before it starts: steps that would ask for a password fail instead.
    public static func setInteractive(_ interactive: Bool) {
        state.withLock { $0.isInteractive = interactive }
    }

    /// Administrator scripts go to the helper instead of the system password dialog.
    public static var runsScriptsWithHelper: Bool {
        state.withLock { $0.mode == .helper && $0.helperIsRunning }
    }

    /// Homebrew's `sudo` asks Hoppery's askpass program, which gets the password from the helper.
    public static var answersSudoWithHelper: Bool {
        state.withLock { $0.mode == .helper && $0.helperIsRunning && $0.helperHasPassword }
    }

    public static var isInteractive: Bool {
        state.withLock { $0.isInteractive }
    }
}
