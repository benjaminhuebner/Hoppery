//
//  LibraryPreviewSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import Foundation

// Not wrapped in `#if DEBUG`: `#Preview` bodies are compiled in Release builds too.

/// A preview package manager whose update check fails as if the Mac were offline; otherwise a `PreviewBackend`.
nonisolated private struct OfflineUpdatesBackend: PackageBackend {
    private let base: PreviewBackend

    init(kind: SourceKind) {
        base = PreviewBackend(kind: kind)
    }

    var kind: SourceKind { base.kind }

    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] { try await base.installedPackages() }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        throw URLError(.notConnectedToInternet)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await base.install(token: token, kind: kind, reporter: reporter)
    }
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await base.upgrade(token: token, kind: kind, reporter: reporter)
    }
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        try await base.uninstall(token: token, kind: kind, removeData: removeData, reporter: reporter)
    }
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await base.adopt(token: token, kind: kind, reporter: reporter)
    }
    func installManager(reporter: OperationReporter) async throws { try await base.installManager(reporter: reporter) }
    func updateManager(reporter: OperationReporter) async throws { try await base.updateManager(reporter: reporter) }
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        base.commandPreview(action, token: token, kind: kind)
    }
}

extension HopperyModel {
    /// A preview model whose update check can't reach the `offline` package managers. Run `previewCheckForUpdates()`
    /// in a `.task` to load it.
    static func previewOffline(_ offline: Set<SourceKind>) -> HopperyModel {
        var services = BrewServices.preview
        for kind in offline {
            services.backends[kind] = OfflineUpdatesBackend(kind: kind)
        }
        return HopperyModel(services: services, preferences: .inMemory(), persistsSources: false)
    }

    func previewCheckForUpdates() async {
        await refreshManagerStatus()
        await refreshCatalog()
        await checkForUpdates(userInitiated: true)
    }
}
