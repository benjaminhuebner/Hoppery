//
//  InstalledModels.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import Foundation

/// Something installed on this Mac, as reported by a backend.
public struct InstalledPackage: Hashable, Codable, Sendable, Identifiable {
    public var appID: AppID
    public var sourceID: SourceID
    public var token: String
    public var kind: PackageKind
    public var installedVersion: String?
    /// Location of the .app bundle for GUI apps, if known.
    public var appPath: URL?
    public var bundleIdentifier: String?
    public var installedAt: Date?
    /// True if installed because another package depends on it (formulae).
    public var isDependency: Bool
    /// Homebrew's name for the package ("Ultimate Vocal Remover"), for installed apps the catalog doesn't list.
    public var displayName: String?
    /// Set when Homebrew deprecated or disabled the package: its reason ("discontinued", "unsigned") or just
    /// "deprecated"/"disabled".
    public var retirement: String?

    public var id: String { "\(sourceID.rawValue)|\(appID.rawValue)" }

    public init(appID: AppID, sourceID: SourceID, token: String, kind: PackageKind, installedVersion: String?,
                appPath: URL? = nil, bundleIdentifier: String? = nil, installedAt: Date? = nil, isDependency: Bool = false) {
        self.appID = appID; self.sourceID = sourceID; self.token = token; self.kind = kind
        self.installedVersion = installedVersion; self.appPath = appPath; self.bundleIdentifier = bundleIdentifier
        self.installedAt = installedAt; self.isDependency = isDependency
    }
}

/// An available update for an installed package.
public struct PendingUpdate: Hashable, Sendable, Identifiable {
    public var appID: AppID
    public var sourceID: SourceID
    public var token: String
    public var kind: PackageKind
    public var installedVersion: String?
    public var availableVersion: String?
    /// True for casks that update themselves (`auto_updates true`); only reported in greedy mode.
    public var isSelfUpdating: Bool
    /// Needs the user's approval (an old zerobrew updates by removing and reinstalling); never installed automatically.
    public var requiresApproval: Bool
    /// Homebrew runs `sudo` for it (an installer package, or uninstall steps of the old version). Automatic updates
    /// skip it unless the helper answers that `sudo` (`HopperyModel.helperAnswersSudo`).
    public var needsAdministrator: Bool

    public var id: String { "\(sourceID.rawValue)|\(appID.rawValue)" }

    public init(appID: AppID, sourceID: SourceID, token: String, kind: PackageKind, installedVersion: String?,
                availableVersion: String?, isSelfUpdating: Bool = false, requiresApproval: Bool = false,
                needsAdministrator: Bool = false) {
        self.appID = appID; self.sourceID = sourceID; self.token = token; self.kind = kind
        self.installedVersion = installedVersion; self.availableVersion = availableVersion
        self.isSelfUpdating = isSelfUpdating; self.requiresApproval = requiresApproval
        self.needsAdministrator = needsAdministrator
    }
}

/// Derived per-app state for buttons and badges.
public enum InstallState: Equatable, Sendable {
    case notInstalled
    case queued(OperationKind)
    case working(OperationKind, progress: Double?)
    case installed(version: String?)
    case updateAvailable(installed: String?, available: String?)
    /// Installed manually (e.g. dragged to /Applications), not managed by any source.
    case installedExternally

    public var isBusy: Bool {
        switch self {
        case .queued, .working: true
        default: false
        }
    }

    public var isInstalled: Bool {
        switch self {
        case .installed, .updateAvailable, .installedExternally: true
        case .working(let kind, _), .queued(let kind): kind != .install
        case .notInstalled: false
        }
    }
}
