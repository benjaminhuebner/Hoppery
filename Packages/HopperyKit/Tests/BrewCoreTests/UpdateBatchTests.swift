//
//  UpdateBatchTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.09.26.
//

import Foundation
import Synchronization
import Testing
@testable import BrewCore

/// A Homebrew backend that records each batch run. In its first run it can "download" until one of the packages is
/// cancelled, then answer like Homebrew stopped for it: that one cancelled, the others interrupted. It can report
/// packages done before the run ends, hold the run open until the test releases it, and end packages other than
/// successfully.
final class BatchRecordingBackend: PackageBackend {
    private let base = PreviewBackend(kind: .homebrew)
    private let recordedRuns = Mutex<[[String]]>([])
    let waitsForCancelInFirstRun: Bool
    /// Reported done (`UpgradeControl.reportUpgraded`) as soon as the run starts.
    let reportsEarly: [String]
    /// The run waits for `release()` before it returns.
    let holds: Bool
    /// Final outcomes other than success.
    let outcomes: [String: UpgradeOutcome]
    private let gate = AsyncStream<Void>.makeStream()
    let installedReads = CallCounter()

    init(waitsForCancelInFirstRun: Bool = false, reportsEarly: [String] = [], holds: Bool = false,
         outcomes: [String: UpgradeOutcome] = [:]) {
        self.waitsForCancelInFirstRun = waitsForCancelInFirstRun
        self.reportsEarly = reportsEarly
        self.holds = holds
        self.outcomes = outcomes
    }

    var runs: [[String]] { recordedRuns.withLock { $0 } }
    func release() { gate.continuation.yield() }

    var kind: SourceKind { .homebrew }
    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] {
        installedReads.increment()
        return try await base.installedPackages()
    }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await base.install(token: token, kind: kind, reporter: reporter)
    }
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        Issue.record("Homebrew updates should run as a batch")
    }
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {}
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {}
    func installManager(reporter: OperationReporter) async throws {}
    func updateManager(reporter: OperationReporter) async throws {}
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        base.commandPreview(action, token: token, kind: kind)
    }

    func upgrade(_ items: [UpgradeItem], control: UpgradeControl) async -> [String: UpgradeOutcome] {
        let run = recordedRuns.withLock { runs in
            runs.append(items.map(\.token))
            return runs.count
        }
        for item in items {
            item.reporter.phase("Downloading")
            item.reporter.progress(0.4)
        }
        if run == 1, waitsForCancelInFirstRun {
            for _ in 0..<500 {
                if let cancelled = items.first(where: { control.isCancelled($0.token) }) {
                    return Dictionary(uniqueKeysWithValues: items.map {
                        ($0.token, $0.token == cancelled.token ? UpgradeOutcome.cancelled : .interrupted)
                    })
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        for token in reportsEarly where items.contains(where: { $0.token == token }) { control.reportUpgraded(token) }
        if holds {
            for await _ in gate.stream { break }
        }
        return Dictionary(uniqueKeysWithValues: items.map { ($0.token, outcomes[$0.token] ?? UpgradeOutcome.succeeded) })
    }
}

@MainActor
@Suite("Homebrew updates started together")
struct UpdateBatchTests {
    private func model(_ backend: BatchRecordingBackend) -> HopperyModel {
        HopperyModel.previewReplacing(backends: [.homebrew: backend, .zerobrew: PreviewBackend(kind: .zerobrew)])
    }

    @Test func updateAllRunsHomebrewUpdatesInOneBatch() async {
        let backend = BatchRecordingBackend()
        let model = model(backend)
        await model.updateAll()
        // firefox and iterm2 come from Homebrew: one run with both, each with its own operation.
        #expect(backend.runs.count == 1)
        #expect(Set(backend.runs.first ?? []) == ["firefox", "iterm2"])
        let updates = model.operations.filter { $0.appID == .cask("firefox") || $0.appID == .cask("iterm2") }
        #expect(updates.count == 2)
        #expect(updates.allSatisfy { $0.kind == .update && $0.state == .succeeded })
        #expect(model.updates[.cask("firefox")] == nil)
        #expect(model.updates[.cask("iterm2")] == nil)
    }

    @Test func eachAppKeepsItsOwnOperation() async throws {
        let backend = BatchRecordingBackend()
        let model = model(backend)
        let firefox = try #require(model.update(.cask("firefox")))
        let iterm = try #require(model.update(.cask("iterm2")))
        #expect(firefox !== iterm)
        #expect(model.activeOperation(for: .cask("firefox")) === firefox)
        // A second request for the same app returns its operation.
        #expect(model.update(.cask("firefox")) === firefox)
        await model.wait(for: [firefox, iterm])
        #expect(backend.runs == [["firefox", "iterm2"]])
        #expect(firefox.state == .succeeded && iterm.state == .succeeded)
        #expect(firefox.progress == 1)
    }

    @Test func cancellingOneAppRunsTheOthersAgain() async throws {
        let backend = BatchRecordingBackend(waitsForCancelInFirstRun: true)
        let model = model(backend)
        let firefox = try #require(model.update(.cask("firefox")))
        let iterm = try #require(model.update(.cask("iterm2")))
        while backend.runs.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(firefox.state == .running && iterm.state == .running)

        model.cancel(firefox)
        await model.wait(for: [firefox, iterm])
        #expect(firefox.state == .cancelled)
        #expect(iterm.state == .succeeded)
        #expect(backend.runs == [["firefox", "iterm2"], ["iterm2"]])
        // The cancelled update is still waiting.
        #expect(model.updates[.cask("firefox")] != nil)
    }

    @Test func cancellingAQueuedAppJustRemovesIt() async throws {
        let backend = BatchRecordingBackend()
        let model = model(backend)
        // Something else holds the Homebrew lane, so the batch waits behind it.
        let install = try #require(model.install(.cask("raycast")))
        let firefox = try #require(model.update(.cask("firefox")))
        let iterm = try #require(model.update(.cask("iterm2")))
        #expect(firefox.state == .queued)
        model.cancel(firefox)
        #expect(firefox.state == .cancelled)
        #expect(model.activeOperation(for: .cask("firefox")) == nil)
        await model.wait(for: [install, iterm])
        #expect(iterm.state == .succeeded)
        #expect(backend.runs == [["iterm2"]])
    }

    @Test func updatesStartedLaterWaitForTheNextBatch() async throws {
        let backend = BatchRecordingBackend(waitsForCancelInFirstRun: true)
        let model = model(backend)
        let firefox = try #require(model.update(.cask("firefox")))
        while backend.runs.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        // The running batch is closed; this one gets its own.
        let iterm = try #require(model.update(.cask("iterm2")))
        #expect(iterm.state == .queued)
        model.cancel(firefox)
        await model.wait(for: [firefox, iterm])
        #expect(backend.runs == [["firefox"], ["iterm2"]])
        #expect(iterm.state == .succeeded)
    }

    @Test func backendsWithoutBatchesUpgradeOneByOne() async {
        let backend = PreviewBackend(kind: .zerobrew)
        let control = UpgradeControl()
        control.cancel("b")
        let outcomes = await backend.upgrade([UpgradeItem(token: "b", kind: .formula, reporter: .discard)],
                                             control: control)
        guard case .cancelled? = outcomes["b"] else {
            Issue.record("b should be cancelled")
            return
        }
    }

    // MARK: Finishing early

    @Test func appsFinishWhileTheOthersStillInstall() async throws {
        let backend = BatchRecordingBackend(reportsEarly: ["firefox"], holds: true)
        let model = model(backend)
        let firefox = try #require(model.update(.cask("firefox")))
        let iterm = try #require(model.update(.cask("iterm2")))
        while firefox.state != .succeeded { try await Task.sleep(for: .milliseconds(5)) }
        // Firefox is done and no longer listed; iTerm is still being updated in the same run.
        #expect(iterm.state == .running)
        #expect(firefox.progress == 1)
        #expect(model.updates[.cask("firefox")] == nil)
        #expect(model.activeOperation(for: .cask("firefox")) == nil)
        let readsBefore = backend.installedReads.count

        backend.release()
        await model.wait(for: [iterm])
        #expect(firefox.state == .succeeded)
        #expect(iterm.state == .succeeded)
        // The installed apps are read once the run is over, so Firefox shows its new version and Open.
        #expect(backend.installedReads.count > readsBefore)
    }

    @Test func anEarlyFinishTheFinalCheckDoesNotConfirmEndsFailed() async throws {
        let message = "Homebrew reported firefox as updated, but still lists the old version as installed. Try updating it again."
        let backend = BatchRecordingBackend(
            reportsEarly: ["firefox"], holds: true,
            outcomes: ["firefox": .failed(BrewError.commandFailed(command: "brew upgrade --cask firefox iterm2",
                                                                  exitCode: 0, message: message))])
        let model = model(backend)
        let update = try #require(model.updates[.cask("firefox")])
        let firefox = try #require(model.update(.cask("firefox")))
        let iterm = try #require(model.update(.cask("iterm2")))
        while firefox.state != .succeeded { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.updates[.cask("firefox")] == nil)

        backend.release()
        await model.wait(for: [firefox, iterm])
        #expect(firefox.state == .failed(message))
        #expect(firefox.log.contains { $0.text == "Error: \(message)" })
        // Listed again, with the failure on its row.
        #expect(model.updates[.cask("firefox")] == update)
        #expect(iterm.state == .succeeded)
    }

    // MARK: While Hoppery uninstalls itself

    @Test func nothingStartsWhileHopperyUninstallsItself() async {
        let backend = BatchRecordingBackend()
        let model = model(backend)
        model.preferences.hasCompletedOnboarding = true
        for phase in [SelfUninstall.Phase.running, .finished] {
            model.selfUninstall.phase = phase
            #expect(model.install(.cask("raycast")) == nil)
            #expect(model.update(.cask("firefox")) == nil)
            #expect(model.uninstall(.cask("iterm2"), removeData: false) == nil)
            #expect(model.adopt(.cask("raycast")) == nil)
            #expect(model.installManager(.homebrew) == nil)
            #expect(model.updateManager(.homebrew) == nil)
            #expect(model.updateManagers().isEmpty)
            await model.updateAll()
            #expect(await !model.performScheduledMaintenance())
            #expect(model.operations.isEmpty, "\(phase)")
        }
        #expect(backend.runs.isEmpty)

        // A failed uninstall gives Hoppery back.
        model.selfUninstall.phase = .failed(.application)
        let op = model.update(.cask("firefox"))
        #expect(op != nil)
        if let op { await model.wait(for: [op]) }
    }

    @Test func aBatchWaitingWhenTheUninstallStartsDoesNotRun() async throws {
        let backend = BatchRecordingBackend()
        let model = model(backend)
        let install = try #require(model.install(.cask("raycast")))
        let firefox = try #require(model.update(.cask("firefox")))
        model.selfUninstall.phase = .running
        await model.wait(for: [install, firefox])
        #expect(firefox.state == .cancelled)
        #expect(backend.runs.isEmpty)
    }
}
