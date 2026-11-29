//
//  CrashReportTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.11.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite("Crash reports")
@MainActor
struct CrashReportTests {
    private static func ips(process: String, bugType: String = "309", timestamp: String = "2026-11-18 14:16:22.00 +0100") -> Data {
        let header = #"{"app_name":"\#(process)","timestamp":"\#(timestamp)","app_version":"1.0","bug_type":"\#(bugType)","name":"\#(process)"}"#
        let body = """
        {"exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"faultingThread":0,
         "threads":[{"queue":"com.apple.main-thread","frames":[
            {"imageIndex":0,"imageOffset":1234,"symbol":"SidebarWidthPin.PinView.apply()"},
            {"imageIndex":1,"imageOffset":36960}]}],
         "usedImages":[{"name":"Hoppery.debug.dylib"},{"name":"AppKit"}]}
        """
        return Data((header + "\n" + body).utf8)
    }

    @Test func readsWhatHelps() throws {
        let crash = try #require(CrashReports.parse(Self.ips(process: "Hoppery")))
        #expect(crash.process == "Hoppery")
        #expect(crash.version == "1.0")
        #expect(crash.summary == "EXC_BREAKPOINT (SIGTRAP), thread 0 (com.apple.main-thread)")
        #expect(crash.frames == ["SidebarWidthPin.PinView.apply()", "AppKit + 36960"])
        #expect(crash.date == CrashReports.parseTimestamp("2026-11-18 14:16:22.00 +0100"))
    }

    @Test func leavesOutOtherAppsAndHangs() {
        #expect(CrashReports.parse(Self.ips(process: "bash")) == nil)
        #expect(CrashReports.parse(Self.ips(process: "Hoppery", bugType: "288")) == nil)
        #expect(CrashReports.parse(Data("not a report".utf8)) == nil)
    }

    @Test func findsRecentReportsInAFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "crash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Self.ips(process: "HopperyAgent").write(to: folder.appending(path: "HopperyAgent-2026-11-18-141622.ips"))
        try Self.ips(process: "bash").write(to: folder.appending(path: "bash-2026-11-18-141622.ips"))
        try Self.ips(process: "Hoppery", timestamp: "2026-11-01 10:00:00.00 +0100")
            .write(to: folder.appending(path: "Hoppery-2026-11-01-100000.ips"))

        let since = try #require(CrashReports.parseTimestamp("2026-11-10 00:00:00.00 +0100"))
        let found = CrashReports.recent(in: folder, since: since)
        #expect(found.map(\.process) == ["HopperyAgent"])
    }

    @Test func mentionsANewCrashOnceAtTheNextLaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "crash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "crash-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = HopperyModel.preview()

        // First launch: nothing to say, and nothing before it counts.
        let firstLaunch = try #require(CrashReports.parseTimestamp("2026-11-18 10:00:00.00 +0100"))
        model.noteCrashSinceLastLaunch(defaults: defaults, now: firstLaunch, reports: folder)
        #expect(model.bannerMessage == nil)

        // The agent crashed after that; the next launch says so, the one after doesn't again.
        try Self.ips(process: "HopperyAgent", timestamp: "2026-11-18 14:16:22.00 +0100")
            .write(to: folder.appending(path: "HopperyAgent-2026-11-18-141622.ips"))
        model.noteCrashSinceLastLaunch(defaults: defaults, now: firstLaunch.addingTimeInterval(8 * 3600), reports: folder)
        #expect(model.bannerMessage?.text.hasPrefix("Hoppery’s background updater quit unexpectedly") == true)
        model.bannerMessage = nil
        model.noteCrashSinceLastLaunch(defaults: defaults, now: firstLaunch.addingTimeInterval(9 * 3600), reports: folder)
        #expect(model.bannerMessage == nil)
    }
}
