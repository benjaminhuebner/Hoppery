//
//  OperationTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.09.26.
//

import Testing
@testable import BrewCore

@MainActor
@Suite(.timeLimit(.minutes(1))) struct OperationTests {
    @Test func operationProgressOnlyMovesForward() {
        let op = BrewOperation(kind: .install, title: "Raycast", appID: .cask("raycast"))
        op.markRunning()
        #expect(op.progress == nil)
        op.apply(.progress(0.4))
        #expect(op.progress == 0.4)
        // A smaller value keeps what was reached.
        op.apply(.progress(0.1))
        #expect(op.progress == 0.4)
        op.apply(.progress(0.85))
        #expect(op.progress == 0.85)
    }

    @Test func cancelIsIgnoredWhileFinalizing() {
        let op = BrewOperation(kind: .install, title: "Test")
        op.markRunning()
        op.isFinalizing = true
        op.cancel()
        #expect(op.state == .running)
    }

    @Test func reporterEventsAreAppliedInOrder() async {
        let op = BrewOperation(kind: .install, title: "Test")
        let reporter = op.makeReporter()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for i in 0..<200 { reporter.output("line \(i)") }
            }
        }
        op.markRunning()
        op.finish(.succeeded)
        #expect(op.log.count == 200)
        #expect(op.log.map(\.text) == (0..<200).map { "line \($0)" })
        reporter.output("late")
        op.drain()
        #expect(op.log.count == 200)
    }

    @Test func thePhaseCountsOnceABackendReportedOne() {
        let op = BrewOperation(kind: .install, title: "Test")
        #expect(op.reportedPhase == nil, "waiting is the operation's own placeholder")
        op.markRunning()
        #expect(op.reportedPhase == nil, "and so is starting")
        op.apply(.phase("Downloading"))
        #expect(op.reportedPhase == "Downloading")
    }

    @Test func theTranscriptMarksCommandLines() {
        let op = BrewOperation(kind: .update, title: "Test")
        op.markRunning()
        op.apply(.command("brew upgrade --cask raycast"))
        op.apply(.echo("Downloading Raycast", .stdout))
        op.apply(.echo("Warning: slow mirror", .stderr))
        #expect(op.transcript == "$ brew upgrade --cask raycast\nDownloading Raycast\nWarning: slow mirror")
    }

    @Test func aLongLogKeepsItsNewestLines() throws {
        let op = BrewOperation(kind: .install, title: "Test")
        op.markRunning()
        let written = 20_000
        for index in 0..<written { op.apply(.echo("line \(index)", .stdout)) }
        #expect(op.log.count < written)
        #expect(op.log.last?.text == "line \(written - 1)")
        #expect(try #require(op.log.first).text == "line \(written - op.log.count)")
    }
}
