//
//  TestSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import Foundation
import Synchronization
import Testing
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

/// Holds everyone who waits on it until `open()`; after that, waiting returns at once.
final class Gate: Sendable {
    private struct State {
        var isOpen = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())

    /// How many are waiting right now.
    var waiting: Int { state.withLock { $0.waiters.count } }

    func wait() async {
        await withCheckedContinuation { continuation in
            let isOpen = state.withLock { state in
                if !state.isOpen { state.waiters.append(continuation) }
                return state.isOpen
            }
            if isOpen { continuation.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { state in
            state.isOpen = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }
}

/// Waits until `condition` holds, looking every few milliseconds. Records an issue and returns false when it still
/// doesn't after `timeout`.
@discardableResult
func waitUntil(timeout: Duration = .seconds(10), isolation: isolated (any Actor)? = #isolation,
               sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("Still not the case after \(timeout)", sourceLocation: sourceLocation)
            return false
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// The preview backend, with counted (and optionally failing) update checks.
struct ScriptedBackend: PackageBackend {
    let base: PreviewBackend
    let outdatedError: BrewError?
    let outdatedDelay: Duration?
    let outdatedCalls: CallCounter
    /// How often the installed packages were read.
    let installedCalls: CallCounter
    /// Reading the installed packages waits for this gate.
    var installedGate: Gate?
    /// An install waits for this gate before it starts.
    var installGate: Gate?

    init(kind: SourceKind, outdatedError: BrewError? = nil, outdatedDelay: Duration? = nil,
         outdatedCalls: CallCounter = CallCounter(), installedCalls: CallCounter = CallCounter()) {
        self.base = PreviewBackend(kind: kind, pace: 0)
        self.outdatedError = outdatedError
        self.outdatedDelay = outdatedDelay
        self.outdatedCalls = outdatedCalls
        self.installedCalls = installedCalls
    }

    var kind: SourceKind { base.kind }
    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] {
        installedCalls.increment()
        await installedGate?.wait()
        return try await base.installedPackages()
    }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        outdatedCalls.increment()
        if let outdatedDelay { try await Task.sleep(for: outdatedDelay) }
        if let outdatedError { throw outdatedError }
        return try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        await installGate?.wait()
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
    final class Inputs: Sendable {
        private let storage = Mutex<[CatalogBuildInput]>([])
        func append(_ input: CatalogBuildInput) { storage.withLock { $0.append(input) } }
        var last: CatalogBuildInput? { storage.withLock { $0.last } }
    }

    let base = PreviewCatalogService()
    let snapshotLoads = CallCounter()
    /// What each load was asked for.
    let inputs = Inputs()

    func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot {
        snapshotLoads.increment()
        inputs.append(input)
        return try await base.loadSnapshot(input, policy: policy)
    }
    func enrichment(for app: CatalogApp) async -> AppEnrichment { await base.enrichment(for: app) }
    func clearCache() async {}
}

extension HopperyModel {
    /// The preview model's state, with some services replaced. Simulated operations take no time, and no app runs.
    static func previewReplacing(catalog: (any CatalogService)? = nil, backends: [SourceKind: any PackageBackend]? = nil,
                                 leftovers: (any LeftoverService)? = nil, system: (any SystemIntegrating)? = nil,
                                 appListCloud: (any AppListCloud)? = nil) -> HopperyModel {
        var services = BrewServices.preview(pace: 0)
        if let catalog { services.catalog = catalog }
        if let backends { services.backends = backends }
        if let leftovers { services.leftovers = leftovers }
        if let system { services.system = system }
        if let appListCloud { services.appListCloud = appListCloud }
        let reference = HopperyModel.preview(pace: 0)
        let model = HopperyModel(services: services, preferences: reference.preferences, persistsSources: false)
        model.isAppRunning = { _, _ in false }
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
