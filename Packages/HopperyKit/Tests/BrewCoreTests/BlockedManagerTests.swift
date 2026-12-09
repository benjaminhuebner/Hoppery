//
//  BlockedManagerTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import Testing
@testable import BrewCore

/// The preview Homebrew on a Mac where Xcode's license agreement isn't accepted until `resolve` ran: detection
/// reports the blocker, and every query and install fails the way `brew` does.
struct LicenseBlockedBackend: PackageBackend {
    let base = PreviewBackend(kind: .homebrew, pace: 0)
    let accepted = CallCounter()
    let queries = CallCounter()

    var kind: SourceKind { .homebrew }
    private func requireLicense() throws {
        if accepted.count == 0 { throw BrewError.blocked(.xcodeLicense) }
    }

    func detect() async -> BackendStatus {
        var status = await base.detect()
        if accepted.count == 0 { status.blocker = .xcodeLicense }
        return status
    }
    func installedPackages() async throws -> [InstalledPackage] {
        queries.increment()
        try requireLicense()
        return try await base.installedPackages()
    }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        queries.increment()
        try requireLicense()
        return try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try requireLicense()
        try await base.install(token: token, kind: kind, reporter: reporter)
    }
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try requireLicense()
        try await base.upgrade(token: token, kind: kind, reporter: reporter)
    }
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        try requireLicense()
        try await base.uninstall(token: token, kind: kind, removeData: removeData, reporter: reporter)
    }
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try requireLicense()
        try await base.adopt(token: token, kind: kind, reporter: reporter)
    }
    func installManager(reporter: OperationReporter) async throws { try await base.installManager(reporter: reporter) }
    func updateManager(reporter: OperationReporter) async throws {
        try requireLicense()
        try await base.updateManager(reporter: reporter)
    }
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        base.commandPreview(action, token: token, kind: kind)
    }
    func resolve(_ blocker: BackendBlocker, reporter: OperationReporter) async throws { accepted.increment() }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct BlockedManagerTests {
    private func blockedModel() async -> (HopperyModel, LicenseBlockedBackend) {
        let backend = LicenseBlockedBackend()
        let model = HopperyModel.previewReplacing(backends: [.homebrew: backend, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        await model.refreshManagerStatus()
        return (model, backend)
    }

    @Test func aBlockedManagerIsAskedAboutOncePerLaunch() async {
        let (model, _) = await blockedModel()
        #expect(model.blocker(for: .homebrew) == .xcodeLicense)
        #expect(model.blockerRequest == BlockerRequest(manager: .homebrew, blocker: .xcodeLicense))
        model.dismissBlockerRequest()
        await model.refreshManagerStatus()
        #expect(model.blockerRequest == nil)
        #expect(model.activeBlocker != nil)
    }

    @Test func aBlockedManagerIsNotQueriedAndKeepsItsApps() async {
        let (model, backend) = await blockedModel()
        model.dismissBlockerRequest()
        await model.checkForUpdates(userInitiated: true)
        #expect(backend.queries.count == 0)
        #expect(model.installed[.cask("firefox")] != nil)
        #expect(model.lastUpdateCheckFailure == nil)
    }

    @Test func whatWasStartedWhileBlockedRunsAfterAgreeing() async {
        let (model, backend) = await blockedModel()
        model.dismissBlockerRequest()

        #expect(model.install(.cask("raycast")) == nil)
        #expect(model.blockerRequest?.blocker == .xcodeLicense)
        #expect(model.operations.isEmpty)

        #expect(await model.resolveBlocker() == nil)
        #expect(backend.accepted.count == 1)
        #expect(model.blocker(for: .homebrew) == nil)
        #expect(model.blockerRequest == nil)
        let install = model.operations.first { $0.appID == .cask("raycast") && $0.kind == .install }
        #expect(install != nil)
        await model.wait(for: model.operations)
        #expect(install?.state == .succeeded)
    }

    @Test func decliningDropsWhatWasStarted() async {
        let (model, backend) = await blockedModel()
        model.dismissBlockerRequest()
        #expect(model.update(.cask("iterm2")) == nil)
        model.dismissBlockerRequest()
        // Accepted elsewhere later (Xcode, Terminal): the update the user gave up on doesn't start by itself.
        backend.accepted.increment()
        await model.refreshManagerStatus()
        #expect(model.blocker(for: .homebrew) == nil)
        #expect(!model.operations.contains { $0.appID == .cask("iterm2") })
    }

    @Test func whatRunsOnItsOwnDoesNotAsk() async {
        let (model, _) = await blockedModel()
        model.dismissBlockerRequest()
        await model.updateAll(automatic: true)
        let managerUpdates = model.updateManagers()
        #expect(model.blockerRequest == nil)
        #expect(!model.operations.contains { $0.sourceID == .homebrew })
        await model.wait(for: managerUpdates)
    }

    @Test func aFailureThatNamesTheBlockerIsLearnedFrom() async {
        // The status is older than the problem (Xcode was updated while Hoppery ran): the install fails once, in
        // plain words, and Hoppery then knows and asks.
        let backend = LicenseBlockedBackend()
        let model = HopperyModel.previewReplacing(backends: [.homebrew: backend, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        let op = model.install(.cask("raycast"))
        await model.wait(for: model.operations)
        #expect(op?.failureMessage?.contains("license agreement") == true)
        #expect(op?.failureMessage?.contains("sudo") == false)
        #expect(model.blocker(for: .homebrew) == .xcodeLicense)
        #expect(model.blockerRequest != nil)
    }
}
