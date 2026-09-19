//
//  OperationTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.09.26.
//

import Testing
@testable import BrewCore

@MainActor
@Suite struct OperationTests {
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
        try? await Task.sleep(for: .milliseconds(50))
        #expect(op.log.count == 200)
    }
}
