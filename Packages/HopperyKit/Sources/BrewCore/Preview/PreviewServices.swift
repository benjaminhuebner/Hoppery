//
//  PreviewServices.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.07.26.
//

import Foundation

// Fake services for SwiftUI previews and tests. They simulate realistic timing and output so
// progress UI and the expert console can be designed without touching the real system.

public struct PreviewCatalogService: CatalogService {
    public init() {}
    public func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot {
        SampleData.snapshot
    }
    public func enrichment(for app: CatalogApp) async -> AppEnrichment {
        AppEnrichment(githubStars: app.isOpenSource == true ? 12_400 : nil,
                      latestReleaseNotes: "Improved startup time.\nFixed a crash when opening large files.",
                      latestReleaseDate: .now.addingTimeInterval(-6 * 86_400))
    }
    public func clearCache() async {}
}

public struct PreviewArtworkService: ArtworkService {
    public init() {}
    public func iconData(for request: ArtworkRequest) async -> Data? { nil }
    public func imageData(at url: URL) async -> Data? { nil }
}

public struct PreviewBackend: PackageBackend {
    public let kind: SourceKind
    public init(kind: SourceKind) { self.kind = kind }

    public func installedPackages() async throws -> [InstalledPackage] {
        SampleData.installed.filter { $0.sourceID == kind.sourceID }
    }
    public func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        SampleData.updates.filter { $0.sourceID == kind.sourceID && (includeSelfUpdating || !$0.isSelfUpdating) }
    }
    public func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await simulate(["==> Upgrading \(token)", "🍺  \(token) was successfully upgraded!"], reporter: reporter)
    }
    public func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        try await simulate(["==> Uninstalling \(token)"], reporter: reporter)
    }
    public func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await simulate(["==> Adopting \(token)"], reporter: reporter)
    }
    public func updateManager(reporter: OperationReporter) async throws {
        try await simulate(["Already up-to-date."], reporter: reporter)
    }
    public func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        let tool = self.kind == .homebrew ? "brew" : "zb"
        let flag = kind == .cask && self.kind == .homebrew ? " --cask" : ""
        switch action {
        case .install: return "\(tool) install\(flag) \(token)"
        case .upgrade: return "\(tool) upgrade\(flag) \(token)"
        case .uninstall: return "\(tool) uninstall\(flag) \(token)"
        case .uninstallRemovingData: return "\(tool) uninstall\(flag) --zap \(token)"
        case .adopt: return "\(tool) install\(flag) --adopt \(token)"
        }
    }
}

public struct PreviewLeftoverService: LeftoverService {
    public init() {}
    public func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem] {
        SampleData.leftovers
    }
    public func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                            reporter: OperationReporter) async throws {}
}
