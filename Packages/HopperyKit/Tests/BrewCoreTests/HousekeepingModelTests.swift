//
//  HousekeepingModelTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import Foundation
import Synchronization
import Testing
@testable import BrewCore

/// The preview backend with housekeeping that records what was asked of it.
struct HousekeepingBackend: PackageBackend {
    final class Pending: Sendable {
        let report = Mutex<HealthReport?>(nil)
    }

    let base: PreviewBackend
    let calls = LineCollector()
    var cleanup: CleanupResult? = CleanupResult(freedBytes: 1_200_000_000, removedItems: 3)
    var refusal: BrewError?
    private let pending = Pending()

    init(kind: SourceKind) { base = PreviewBackend(kind: kind) }

    var kind: SourceKind { base.kind }
    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] { try await base.installedPackages() }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {}
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        calls.append("upgrade \(token)")
    }
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {}
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {}
    func installManager(reporter: OperationReporter) async throws {}
    func updateManager(reporter: OperationReporter) async throws {}
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String { "" }

    func cleanUp(automatic: Bool, reporter: OperationReporter) async throws -> CleanupResult? {
        calls.append(automatic ? "cleanup automatic" : "cleanup")
        if let refusal { throw refusal }
        return cleanup
    }
    func cleanupEstimate() async -> Int64? { 666_600_000 }
    func unneededDependencies() async throws -> [String] { ["lame", "x264"] }
    func removeDependencies(_ names: [String], reporter: OperationReporter) async throws -> CleanupResult {
        calls.append("remove \(names.joined(separator: " "))")
        if let refusal { throw refusal }
        return CleanupResult(freedBytes: 0)
    }
    func checkHealth(_ request: HealthCheckRequest, reporter: OperationReporter) async -> HealthReport? {
        calls.append("health \(request.trigger.rawValue)")
        return HealthReport()
    }
    func takeHealthReport() -> HealthReport? {
        pending.report.withLock { report in
            defer { report = nil }
            return report
        }
    }
    func storePending(_ report: HealthReport) { pending.report.withLock { $0 = report } }
    func resolveNotice(_ notice: HomebrewNotice, reporter: OperationReporter) async throws -> HealthReport? {
        calls.append("resolve \(notice.rawValue)")
        return HealthReport()
    }
}

@MainActor
@Suite struct HousekeepingModelTests {
    private let url = FileManager.default.temporaryDirectory.appending(path: "housekeeping-\(UUID().uuidString).json")

    private func model(homebrew: HousekeepingBackend = HousekeepingBackend(kind: .homebrew),
                       zerobrew: HousekeepingBackend = HousekeepingBackend(kind: .zerobrew)) -> HopperyModel {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: homebrew, .zerobrew: zerobrew])
        model.loadHousekeeping(from: url)
        return model
    }

    @Test func cleanupIsDueWeeklyAndHealthChecksDaily() {
        let model = model()
        #expect(model.isCleanupDue)
        #expect(model.isHealthCheckDue)
        model.housekeeping.record.lastCleanupAttempt = .now.addingTimeInterval(-6 * 86_400)
        model.housekeeping.record.lastHealthCheck = .now.addingTimeInterval(-3600)
        #expect(!model.isCleanupDue)
        #expect(!model.isHealthCheckDue)
        model.housekeeping.record.lastCleanupAttempt = .now.addingTimeInterval(-7 * 86_400 - 60)
        model.housekeeping.record.lastHealthCheck = .now.addingTimeInterval(-21 * 3600)
        #expect(model.isCleanupDue)
        #expect(model.isHealthCheckDue)
    }

    @Test func cleanupRecordsWhatWasFreedAndKeepsItOnDisk() async {
        defer { try? FileManager.default.removeItem(at: url) }
        let homebrew = HousekeepingBackend(kind: .homebrew)
        var zerobrew = HousekeepingBackend(kind: .zerobrew)
        zerobrew.cleanup = CleanupResult(freedBytes: nil, removedItems: 0)
        let model = model(homebrew: homebrew, zerobrew: zerobrew)
        await model.cleanUp(automatic: true)
        #expect(homebrew.calls.lines == ["cleanup automatic"])
        #expect(zerobrew.calls.lines == ["cleanup automatic"])
        let record = model.housekeeping.record.lastCleanup
        #expect(record?.freedBytes == 1_200_000_000)
        #expect(record?.automatic == true)
        // Kept to the second (ISO 8601).
        let stored = HousekeepingRecord.load(from: url).lastCleanup
        #expect(stored?.freedBytes == 1_200_000_000)
        #expect(stored.map { abs($0.date.timeIntervalSince(record?.date ?? .distantPast)) < 1 } == true)
        #expect(!model.isCleanupDue)
    }

    @Test func aRefusedCleanupWritesNothingAndStaysDue() async {
        defer { try? FileManager.default.removeItem(at: url) }
        var homebrew = HousekeepingBackend(kind: .homebrew)
        homebrew.refusal = .unsupported("Safe mode: Hoppery won’t change this Mac.")
        var zerobrew = HousekeepingBackend(kind: .zerobrew)
        zerobrew.refusal = .unsupported("Safe mode: Hoppery won’t change this Mac.")
        let model = model(homebrew: homebrew, zerobrew: zerobrew)
        await model.cleanUpNow()
        #expect(model.housekeeping.record.lastCleanup == nil)
        #expect(model.isCleanupDue)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(model.housekeeping.failure?.contains("Safe mode") == true)
    }

    @Test func blockedMissingOrTurnedOffManagersAreLeftAlone() async {
        let homebrew = HousekeepingBackend(kind: .homebrew)
        let zerobrew = HousekeepingBackend(kind: .zerobrew)
        let model = model(homebrew: homebrew, zerobrew: zerobrew)
        model.managerStatus[.homebrew]?.blocker = .xcodeLicense
        model.setSource(.zerobrew, enabled: false)
        await model.cleanUp(automatic: true)
        await model.runScheduledHealthCheck()
        #expect(homebrew.calls.lines.isEmpty)
        #expect(zerobrew.calls.lines.isEmpty)
        #expect(!model.canCleanUp)
    }

    @Test func thePassChecksHomebrewBeforeUpdatesAndCleansUpAfterThem() async {
        defer { try? FileManager.default.removeItem(at: url) }
        let homebrew = HousekeepingBackend(kind: .homebrew)
        let zerobrew = HousekeepingBackend(kind: .zerobrew)
        let model = model(homebrew: homebrew, zerobrew: zerobrew)
        model.preferences.lastHomebrewUpdate = .now
        model.preferences.lastZerobrewUpdate = .now
        model.preferences.autoUpdateApps = true
        // jq (zerobrew) is the update the pass installs; an app the test Mac runs might be held back. Formulae are
        // updated only in expert mode, where the store has them.
        model.preferences.expertMode = true
        // Recently cleaned: only the pass's updates make it clean up now.
        model.housekeeping.record.lastCleanupAttempt = .now
        model.housekeeping.record.lastCleanup = CleanupRecord(date: .now.addingTimeInterval(-60), freedBytes: 0, automatic: true)
        await model.performScheduledMaintenance()
        #expect(homebrew.calls.lines.first == "health scheduled")
        #expect(homebrew.calls.lines.last == "cleanup automatic")
        #expect(zerobrew.calls.lines == ["upgrade jq", "cleanup automatic"])
    }

    @Test func aPassWithoutUpdatesCleansUpOnlyWhenDue() async {
        let homebrew = HousekeepingBackend(kind: .homebrew)
        let model = model(homebrew: homebrew)
        model.housekeeping.record.lastCleanupAttempt = .now
        model.housekeeping.record.lastHealthCheck = .now
        await model.runScheduledCleanup(afterUpdates: false)
        await model.runScheduledHealthCheck()
        #expect(homebrew.calls.lines.isEmpty)
        await model.runScheduledCleanup(afterUpdates: true)
        #expect(homebrew.calls.lines == ["cleanup automatic"])
    }

    @Test func nothingRunsWhileHopperyRemovesItself() async {
        let homebrew = HousekeepingBackend(kind: .homebrew)
        let model = model(homebrew: homebrew)
        model.selfUninstall.phase = .running
        await model.cleanUp(automatic: true)
        await model.runScheduledHealthCheck()
        await model.refreshStorageEstimate()
        #expect(homebrew.calls.lines.isEmpty)
    }

    @Test func noticesComeFromTheLatestReportAndOnlyThoseWithoutActionCanBeClosed() {
        defer { try? FileManager.default.removeItem(at: url) }
        let model = model()
        model.applyHealthReport(HealthReport(notices: [.repairNeedsPermission, .macOSUnsupported]))
        #expect(model.visibleHomebrewNotice == .repairNeedsPermission)
        model.dismissHomebrewNotice()
        #expect(model.visibleHomebrewNotice == .repairNeedsPermission)
        model.applyHealthReport(HealthReport(notices: [.macOSUnsupported]))
        #expect(model.visibleHomebrewNotice == .macOSUnsupported)
        model.dismissHomebrewNotice()
        #expect(model.visibleHomebrewNotice == nil)
        #expect(HousekeepingRecord.load(from: url).dismissedNotices == [.macOSUnsupported])
        // A blocked Homebrew's own question comes first.
        model.applyHealthReport(HealthReport(notices: [.developerToolsMissing]))
        model.managerStatus[.homebrew]?.blocker = .xcodeLicense
        #expect(model.visibleHomebrewNotice == nil)
    }

    @Test func aReadOnlyReportIsShownButNeverWritten() {
        defer { try? FileManager.default.removeItem(at: url) }
        let model = model()
        model.applyHealthReport(HealthReport(notices: [.repairNeedsPermission], isReadOnly: true))
        #expect(model.visibleHomebrewNotice == .repairNeedsPermission)
        model.housekeeping.save()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aReportFromAFailureIsTakenWhenOperationsEnd() async {
        let homebrew = HousekeepingBackend(kind: .homebrew)
        homebrew.storePending(HealthReport(notices: [.developerToolsMissing], repaired: ["Removed broken links"]))
        let model = model(homebrew: homebrew)
        await model.refreshInstalled()
        #expect(model.visibleHomebrewNotice == .developerToolsMissing)
    }

    @Test func theNoticeButtonAsksTheBackendAndClearsTheNotice() async {
        let homebrew = HousekeepingBackend(kind: .homebrew)
        let model = model(homebrew: homebrew)
        model.applyHealthReport(HealthReport(notices: [.repairNeedsPermission]))
        let failure = await model.resolveHomebrewNotice()
        #expect(failure == nil)
        #expect(homebrew.calls.lines == ["resolve repairNeedsPermission"])
        #expect(model.visibleHomebrewNotice == nil)
    }

    @Test func listedDependenciesAreRemovedOnlyOnRequest() async {
        let homebrew = HousekeepingBackend(kind: .homebrew)
        let model = model(homebrew: homebrew)
        await model.refreshStorageEstimate()
        #expect(model.housekeeping.reclaimableBytes == 666_600_000 * Int64(model.housekeepingManagers.count))
        #expect(model.housekeeping.unneededDependencies.contains("lame"))
        #expect(!homebrew.calls.lines.contains { $0.hasPrefix("remove") })
        await model.removeUnneededDependencies()
        #expect(homebrew.calls.lines.contains { $0.hasPrefix("remove lame x264") })
    }

    @Test func aRecordFromANewerVersionStillLoads() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let json = #"{"lastHealthCheck": "2026-10-17T10:00:00Z", "notices": ["repairNeedsPermission", "somethingNew"], "dismissedNotices": []}"#
        try Data(json.utf8).write(to: url)
        let record = HousekeepingRecord.load(from: url)
        #expect(record.notices == [.repairNeedsPermission])
        #expect(record.lastHealthCheck != nil)
    }

    @Test func cleanupResultsAddUp() {
        let known = CleanupResult(freedBytes: 10, removedItems: 1)
        let unknown = CleanupResult(freedBytes: nil, removedItems: 2)
        #expect((known + unknown) == CleanupResult(freedBytes: 10, removedItems: 3))
        #expect((unknown + unknown).freedBytes == nil)
    }
}
