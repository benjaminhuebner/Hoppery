//
//  ZerobrewBackend+Housekeeping.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.10.26.
//

import BrewCore
import Foundation

extension ZerobrewBackend {
    /// `zb gc` removes store entries no installed package links to any more (old versions). It has no dry run, so
    /// there's no estimate. zerobrew's `doctor --repair` isn't run: what it changes isn't documented.
    public func cleanUp(automatic: Bool, reporter: OperationReporter) async throws -> CleanupResult? {
        guard let path = executablePath, isInitialized else { return nil }
        reporter.phase(BrewOutputParser.Phase.cleaningUp)
        let result = try await executor.stream(command(["gc"], at: path)) { line in
            reporter.output(line.text, stream: line.stream == .stderr ? .stderr : .stdout)
        }
        guard result.succeeded else { throw Self.queryFailure(result, command: "zb gc") }
        return HousekeepingOutput.zerobrewGarbageCollection(result.stdout + "\n" + result.stderr)
    }
}
