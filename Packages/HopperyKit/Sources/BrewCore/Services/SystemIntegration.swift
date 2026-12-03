//
//  SystemIntegration.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import Foundation
import ServiceManagement

/// Hoppery's parts that macOS runs on their own, registered with `SMAppService` and listed in System Settings →
/// General → Login Items & Extensions.
public enum BackgroundItem: String, Sendable, CaseIterable {
    /// HopperyAgent: a launch agent that updates apps and package managers while Hoppery is closed.
    case updater
    /// HopperyHelper: the root daemon that runs the steps needing administrator rights.
    case helper

    /// The launchd plist inside `Hoppery.app/Contents/Library`.
    public var plistName: String {
        switch self {
        case .updater: "com.benjaminhuebner.Hoppery.agent.plist"
        case .helper: PrivilegedHelper.plistName
        }
    }
}

public enum BackgroundItemStatus: Sendable, Hashable {
    case notRegistered
    /// Registered and allowed: macOS runs it.
    case enabled
    /// Registered, but switched off in System Settings (or, for the helper, not allowed yet).
    case requiresApproval
    /// This build can't register it (a Debug build, or an unsigned copy).
    case unavailable
}

/// Registers the background items and uninstalls Hoppery. Previews, tests and Debug builds use
/// `NoSystemIntegration`, so a development build never registers or removes anything.
public protocol SystemIntegrating: Sendable {
    func status(of item: BackgroundItem) -> BackgroundItemStatus
    func register(_ item: BackgroundItem) throws
    func unregister(_ item: BackgroundItem) async throws
    /// Opens System Settings → General → Login Items & Extensions.
    func openLoginItemsSettings()
    /// Removes the items, what Hoppery added to the system and its files, step by step.
    var selfUninstaller: any SelfUninstalling { get }
    /// Whether Hoppery may update and remove other apps (`AppManagementProbe`), trying `apps` first.
    func appManagementStatus(trying apps: [URL]) async -> AppManagementStatus
    /// Opens System Settings → Privacy & Security → App Management.
    func openAppManagementSettings() async
    /// Whether Hoppery may read other apps' data (`AppDataAccessProbe`); the first time, macOS asks.
    func appDataAccessStatus() async -> AppDataAccessStatus
    /// Only Full Disk Access gives other apps' data; macOS never asks (`AppDataAccessProbe.needsFullDiskAccess`).
    var appDataNeedsFullDiskAccess: Bool { get }
    /// Opens System Settings → Privacy & Security → Full Disk Access.
    func openFullDiskAccessSettings() async
}

extension SystemIntegrating {
    /// Development builds and tests don't look: they can't tell.
    public func appManagementStatus(trying apps: [URL]) async -> AppManagementStatus { .cannotTell }
    public func openAppManagementSettings() async {}
    public func appDataAccessStatus() async -> AppDataAccessStatus { .cannotTell }
    public var appDataNeedsFullDiskAccess: Bool { false }
    public func openFullDiskAccessSettings() async {}
}

/// Nothing is registered; every item is unavailable, and nothing is uninstalled.
public struct NoSystemIntegration: SystemIntegrating {
    public init() {}
    public func status(of item: BackgroundItem) -> BackgroundItemStatus { .unavailable }
    public func register(_ item: BackgroundItem) throws {}
    public func unregister(_ item: BackgroundItem) async throws {}
    public func openLoginItemsSettings() {}
    public var selfUninstaller: any SelfUninstalling { UnavailableSelfUninstaller() }
}

/// `SMAppService.agent` / `.daemon` with the plists in the app bundle.
public struct LiveSystemIntegration: SystemIntegrating {
    public init() {}

    private func service(_ item: BackgroundItem) -> SMAppService {
        switch item {
        case .updater: .agent(plistName: item.plistName)
        case .helper: .daemon(plistName: item.plistName)
        }
    }

    public func status(of item: BackgroundItem) -> BackgroundItemStatus {
        // The helper only works for a copy signed by a team (it checks Hoppery's signature).
        if item == .helper, HopperyCode.teamIdentifier == nil { return .unavailable }
        switch service(item).status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        // `.notFound` also comes back before the first registration; registering then says what's wrong.
        case .notRegistered, .notFound: return .notRegistered
        @unknown default: return .notRegistered
        }
    }

    public func register(_ item: BackgroundItem) throws {
        try service(item).register()
    }

    public func unregister(_ item: BackgroundItem) async throws {
        try await service(item).unregister()
    }

    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    public var selfUninstaller: any SelfUninstalling { LiveSelfUninstaller(system: self) }

    public func appManagementStatus(trying apps: [URL]) async -> AppManagementStatus {
        // Off the main actor: reading the signatures of a few dozen apps takes a moment.
        await Task.detached(priority: .utility) { AppManagementProbe.status(trying: apps) }.value
    }

    public func openAppManagementSettings() async {
        await AppManagementProbe.openSettings()
    }

    public func appDataAccessStatus() async -> AppDataAccessStatus {
        // Off the main actor: the first time, the read waits until the user answers macOS's prompt.
        await Task.detached(priority: .userInitiated) { AppDataAccessProbe.status() }.value
    }

    public var appDataNeedsFullDiskAccess: Bool { AppDataAccessProbe.needsFullDiskAccess }

    public func openFullDiskAccessSettings() async {
        await AppDataAccessProbe.openSettings()
    }
}
