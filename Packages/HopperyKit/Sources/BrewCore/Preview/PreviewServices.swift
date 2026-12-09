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
    /// Scales the simulated waits: 1 in previews, 0 in tests, where an operation finishes without waiting.
    let pace: Double

    public init(kind: SourceKind) { self.init(kind: kind, pace: 1) }
    init(kind: SourceKind, pace: Double) {
        self.kind = kind
        self.pace = pace
    }

    public func detect() async -> BackendStatus {
        BackendStatus(isInstalled: true, version: kind == .homebrew ? "7.0.13" : "0.4.2",
                      executablePath: kind == .homebrew ? "/opt/homebrew/bin/brew" : "~/.local/bin/zb",
                      lastUpdated: .now.addingTimeInterval(-3600),
                      supportedKinds: kind == .homebrew ? [.cask, .formula] : [.formula],
                      note: kind == .zerobrew ? "Command line tools only" : nil)
    }
    public func installedPackages() async throws -> [InstalledPackage] {
        SampleData.installed.filter { $0.sourceID == kind.sourceID }
    }
    public func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        SampleData.updates.filter { $0.sourceID == kind.sourceID && (includeSelfUpdating || !$0.isSelfUpdating) }
    }
    public func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await simulate(["==> Fetching downloads for: \(token)", "==> Installing \(token)", "🍺  \(token) was successfully installed!"], reporter: reporter)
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
    public func installManager(reporter: OperationReporter) async throws {
        try await simulate(["Downloading installer…", "Installing…", "Done."], reporter: reporter)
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

    private func simulate(_ lines: [String], reporter: OperationReporter) async throws {
        reporter.command(commandPreview(.install, token: "…", kind: .cask))
        reporter.phase("Downloading")
        for step in 1...10 {
            try await pause(.milliseconds(180))
            reporter.progress(Double(step) / 10 * 0.8)
        }
        reporter.phase("Installing")
        for line in lines {
            try await pause(.milliseconds(250))
            reporter.output(line)
        }
        reporter.progress(1)
    }

    private func pause(_ duration: Duration) async throws {
        if pace > 0 { try await Task.sleep(for: duration * pace) } else { try Task.checkCancellation() }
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

extension BrewServices {
    public static var preview: BrewServices { preview(pace: 1) }

    /// - Parameter pace: how long simulated operations take (`PreviewBackend.pace`).
    static func preview(pace: Double) -> BrewServices {
        BrewServices(
            catalog: PreviewCatalogService(),
            artwork: PreviewArtworkService(),
            backends: [.homebrew: PreviewBackend(kind: .homebrew, pace: pace),
                       .zerobrew: PreviewBackend(kind: .zerobrew, pace: pace)],
            leftovers: PreviewLeftoverService()
        )
    }
}

extension HopperyModel {
    /// A fully populated model for previews: catalog, installed apps, updates, both managers installed.
    /// - Parameter taps: two third-party taps were added (Settings → Sources).
    public static func preview(expertMode: Bool = false, onboarded: Bool = true, taps: Bool = false) -> HopperyModel {
        preview(expertMode: expertMode, onboarded: onboarded, taps: taps, pace: 1)
    }

    /// The preview model whose simulated operations take `pace` times as long (0 in tests). No app counts as
    /// running, so this Mac's open apps don't change which updates run on their own.
    static func preview(expertMode: Bool = false, onboarded: Bool = true, taps: Bool = false,
                        pace: Double) -> HopperyModel {
        let preferences = Preferences.inMemory()
        preferences.expertMode = expertMode
        preferences.hasCompletedOnboarding = onboarded
        let model = HopperyModel(services: .preview(pace: pace), preferences: preferences, persistsSources: false)
        model.isAppRunning = { _, _ in false }
        // The sample apps come from both package managers: zerobrew is on here (a new install starts with it off).
        model.sources = PackageSource.defaults.map { source in
            var source = source
            source.isEnabled = true
            return source
        }
        model.snapshot = SampleData.snapshot
        model.catalogPhase = .loaded
        model.managerStatus = [
            .homebrew: BackendStatus(isInstalled: true, version: "7.0.13", executablePath: "/opt/homebrew/bin/brew",
                                     lastUpdated: .now.addingTimeInterval(-3600), supportedKinds: [.cask, .formula]),
            .zerobrew: BackendStatus(isInstalled: true, version: "0.4.2", executablePath: "~/.local/bin/zb",
                                     lastUpdated: .now.addingTimeInterval(-7200), supportedKinds: [.formula], note: "Command line tools only"),
        ]
        model.installed = Dictionary(uniqueKeysWithValues: SampleData.installed.map { ($0.appID, $0) })
        model.updates = Dictionary(uniqueKeysWithValues: SampleData.updates.map { ($0.appID, $0) })
        model.hasLoadedInstalled = true
        model.openableApps = Set(model.installed.filter { $0.value.kind != .formula }.keys)
        model.preferences.lastUpdateCheck = .now.addingTimeInterval(-1800)
        model.selfUpdater = PreviewSelfUpdater(lastUpdateCheck: .now.addingTimeInterval(-5400))
        if taps { model.tapCatalog = SampleData.tapCatalog }
        return model
    }

    /// A model in the state of a first launch: nothing installed, nothing detected yet.
    public static func previewFirstLaunch() -> HopperyModel {
        let model = HopperyModel(services: .preview, preferences: .inMemory(), persistsSources: false)
        model.managerStatus = [.homebrew: .notInstalled, .zerobrew: .notInstalled]
        return model
    }

    /// Starts a fake operation, for designing progress UI in previews.
    @discardableResult
    public func previewStartInstall(_ id: AppID) -> BrewOperation? {
        install(id)
    }
}
