//
//  BackendStatus.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import Foundation

/// Something outside a package manager that keeps it from running any command, although it is installed.
public enum BackendBlocker: String, Hashable, Sendable, Codable {
    /// Xcode's license agreement hasn't been accepted, so Homebrew refuses every command except `--version`.
    case xcodeLicense
}

/// Detection result for a package manager.
public struct BackendStatus: Hashable, Sendable, Codable {
    public var isInstalled: Bool
    public var version: String?
    public var executablePath: String?
    /// Last time the manager itself / its index was updated (best effort).
    public var lastUpdated: Date?
    /// Package kinds this manager can install on this machine.
    public var supportedKinds: Set<PackageKind>
    /// Human-readable note, e.g. "Command line tools only".
    public var note: String?
    /// Set when the manager is installed but can't run until this is resolved (`PackageBackend.resolve`).
    public var blocker: BackendBlocker?

    public init(isInstalled: Bool, version: String? = nil, executablePath: String? = nil, lastUpdated: Date? = nil,
                supportedKinds: Set<PackageKind> = [], note: String? = nil, blocker: BackendBlocker? = nil) {
        self.isInstalled = isInstalled; self.version = version; self.executablePath = executablePath
        self.lastUpdated = lastUpdated; self.supportedKinds = supportedKinds; self.note = note
        self.blocker = blocker
    }

    /// Installed and able to run commands.
    public var isUsable: Bool { isInstalled && blocker == nil }

    public static let notInstalled = BackendStatus(isInstalled: false)
    public static let unknown = BackendStatus(isInstalled: false, note: "Checking…")
}
