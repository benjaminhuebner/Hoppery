//
//  TestSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import Foundation
import Synchronization
@testable import BrewCore

final class LineCollector: Sendable {
    private let storage = Mutex<[String]>([])
    func append(_ line: String) { storage.withLock { $0.append(line) } }
    var lines: [String] { storage.withLock { $0 } }
}

final class CallCounter: Sendable {
    private let storage = Mutex(0)
    func increment() { storage.withLock { $0 += 1 } }
    var count: Int { storage.withLock { $0 } }
}

/// The preview backend, with counted (and optionally failing) update checks.
struct ScriptedBackend: PackageBackend {
    let base: PreviewBackend
    let outdatedError: BrewError?
    let outdatedDelay: Duration?
    let outdatedCalls: CallCounter
    /// How often the installed packages were read.
    let installedCalls: CallCounter

    init(kind: SourceKind, outdatedError: BrewError? = nil, outdatedDelay: Duration? = nil,
         outdatedCalls: CallCounter = CallCounter(), installedCalls: CallCounter = CallCounter()) {
        self.base = PreviewBackend(kind: kind)
        self.outdatedError = outdatedError
        self.outdatedDelay = outdatedDelay
        self.outdatedCalls = outdatedCalls
        self.installedCalls = installedCalls
    }

    var kind: SourceKind { base.kind }
    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] {
        installedCalls.increment()
        return try await base.installedPackages()
    }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        outdatedCalls.increment()
        if let outdatedDelay { try await Task.sleep(for: outdatedDelay) }
        if let outdatedError { throw outdatedError }
        return try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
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

    /// Typed console commands: recorded in `consoleCommands`, answering with one line of output.
    var consoleCommands: LineCollector?
    func runConsoleCommand(_ arguments: [String], onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32 {
        guard let consoleCommands else { throw BrewError.unsupported("No console") }
        consoleCommands.append(arguments.joined(separator: " "))
        onLine(ProcessLine(text: "Output of \(arguments.joined(separator: " "))", stream: .stdout))
        return 0
    }
}

/// Moving leftovers to the Trash ends as when the user dismisses the administrator prompt.
struct DismissedPromptLeftovers: LeftoverService {
    func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem] { [] }
    func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                     reporter: OperationReporter) async throws { throw BrewError.userCancelled }
}

/// The preview catalog, with counted snapshot loads.
struct CountingCatalog: CatalogService {
    let base = PreviewCatalogService()
    let snapshotLoads = CallCounter()

    func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot {
        snapshotLoads.increment()
        return try await base.loadSnapshot(input, policy: policy)
    }
    func enrichment(for app: CatalogApp) async -> AppEnrichment { await base.enrichment(for: app) }
    func clearCache() async {}
}

extension HopperyModel {
    /// The preview model's state, with some services replaced.
    static func previewReplacing(catalog: (any CatalogService)? = nil, backends: [SourceKind: any PackageBackend]? = nil,
                                 leftovers: (any LeftoverService)? = nil, system: (any SystemIntegrating)? = nil,
                                 appListCloud: (any AppListCloud)? = nil) -> HopperyModel {
        var services = BrewServices.preview
        if let catalog { services.catalog = catalog }
        if let backends { services.backends = backends }
        if let leftovers { services.leftovers = leftovers }
        if let system { services.system = system }
        if let appListCloud { services.appListCloud = appListCloud }
        let reference = HopperyModel.preview()
        let model = HopperyModel(services: services, preferences: reference.preferences, persistsSources: false)
        model.sources = reference.sources
        model.snapshot = reference.snapshot
        model.catalogPhase = .loaded
        model.managerStatus = reference.managerStatus
        model.installed = reference.installed
        model.updates = reference.updates
        model.hasLoadedInstalled = true
        return model
    }
}
