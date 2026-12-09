//
//  HopperyItselfTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

import Foundation
import Synchronization
import Testing
@testable import BrewCore

/// Hoppery installed from a tap: `brew upgrade` or `brew uninstall` would quit the running app halfway.
@MainActor
@Suite("Hoppery's own cask", .timeLimit(.minutes(1)))
struct HopperyItselfTests {
    private static let hoppery = AppID.cask("example/tap/hoppery")

    /// The preview model with Hoppery's cask installed, an update for it found, and then the catalog loaded.
    private static func model(bundleIdentifier: String?, appPath: URL? = nil,
                              backend: (any PackageBackend)? = nil) -> HopperyModel {
        let model = backend.map {
            HopperyModel.previewReplacing(backends: [.homebrew: $0], system: SucceedingSystem())
        } ?? HopperyModel.preview(pace: 0)
        model.installed[hoppery] = InstalledPackage(appID: hoppery, sourceID: .homebrew, token: hoppery.token,
                                                    kind: .cask, installedVersion: "1.0", appPath: appPath)
        model.updates[hoppery] = PendingUpdate(appID: hoppery, sourceID: .homebrew, token: hoppery.token, kind: .cask,
                                               installedVersion: "1.0", availableVersion: "1.1")
        var snapshot = model.snapshot
        snapshot.apps[hoppery] = CatalogApp(id: hoppery, kind: .cask, name: "Hoppery", version: "1.1",
                                            bundleIdentifier: bundleIdentifier, appArtifacts: ["Hoppery.app"])
        model.snapshot = snapshot
        model.openableApps.insert(hoppery)
        return model
    }

    @Test(arguments: [HopperyCode.appIdentifier, nil])
    func homebrewNeverUpdatesIt(bundleIdentifier: String?) {
        let model = Self.model(bundleIdentifier: bundleIdentifier)
        #expect(model.isHopperyItself(Self.hoppery))
        #expect(model.installState(for: Self.hoppery) == .installed(version: "1.0"))
        #expect(!model.pendingUpdates.contains { $0.appID == Self.hoppery })
        #expect(model.update(Self.hoppery) == nil)
        // Other apps still update.
        #expect(model.pendingUpdates.contains { $0.appID == .cask("iterm2") })
    }

    @Test func uninstallingItOpensUninstallHoppery() {
        let model = Self.model(bundleIdentifier: HopperyCode.appIdentifier)
        #expect(model.uninstall(Self.hoppery, removeData: false) == nil)
        #expect(model.selfUninstall.isRequested)
        #expect(model.activeOperations.isEmpty)
    }

    @Test func anotherAppNamedLikeItIsAnOrdinaryApp() {
        let model = Self.model(bundleIdentifier: "com.example.hoppery")
        #expect(!model.isHopperyItself(Self.hoppery))
        #expect(model.pendingUpdates.contains { $0.appID == Self.hoppery })
        #expect(!model.isHopperyItself(.cask("firefox")))
    }

    /// Uninstall Hoppery moved the app to the Trash; `brew upgrade --greedy` would otherwise install it again.
    @Test func uninstallHopperyForgetsItsCaskOnceTheAppIsGone() async {
        let backend = ForgetRecordingBackend()
        let gone = URL(filePath: "/nonexistent-\(UUID().uuidString)/Hoppery.app")
        let model = Self.model(bundleIdentifier: HopperyCode.appIdentifier, appPath: gone, backend: backend)
        model.hasFinishedStartup = true
        await model.uninstallHoppery()
        #expect(model.selfUninstall.phase == .finished)
        #expect(backend.forgotten == [Self.hoppery.token])
    }

    /// Another copy still where Homebrew put it: Homebrew's uninstall would delete it, so the record stays.
    @Test func aCaskCopyThatIsStillThereStaysInHomebrew() async {
        let backend = ForgetRecordingBackend()
        let model = Self.model(bundleIdentifier: HopperyCode.appIdentifier, appPath: URL.temporaryDirectory,
                               backend: backend)
        model.hasFinishedStartup = true
        await model.uninstallHoppery()
        #expect(model.selfUninstall.phase == .finished)
        #expect(backend.forgotten.isEmpty)
    }
}

/// The preview backend, recording what it was told to forget.
private final class ForgetRecordingBackend: PackageBackend {
    private let base = PreviewBackend(kind: .homebrew, pace: 0)
    private let calls = Mutex<[String]>([])
    var forgotten: [String] { calls.withLock { $0 } }

    var kind: SourceKind { base.kind }
    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] { try await base.installedPackages() }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {}
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {}
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {}
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {}
    func installManager(reporter: OperationReporter) async throws {}
    func updateManager(reporter: OperationReporter) async throws {}
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String { "" }
    func forgetRemovedApp(token: String) async throws { calls.withLock { $0.append(token) } }
}

/// No background items, and an uninstall whose every step succeeds.
private struct SucceedingSystem: SystemIntegrating {
    private struct Uninstaller: SelfUninstalling {
        func plan() async -> [SelfUninstallStep] { [.userFiles, .application] }
        func perform(_ step: SelfUninstallStep) async throws {}
    }

    func status(of item: BackgroundItem) -> BackgroundItemStatus { .notRegistered }
    func register(_ item: BackgroundItem) throws {}
    func unregister(_ item: BackgroundItem) async throws {}
    func openLoginItemsSettings() {}
    var selfUninstaller: any SelfUninstalling { Uninstaller() }
}
