//
//  TerminalProcessTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
import Foundation
import Testing
@testable import BrewEngine

@Suite("Terminal process")
struct TerminalProcessTests {
    @Test("The command runs in a 200×50 terminal")
    func commandSeesATerminal() async throws {
        let command = ShellCommand(
            executable: "/bin/sh", arguments: ["-c", "if [ -t 1 ]; then echo tty; else echo pipe; fi; stty -f /dev/stdout size"],
            usePTY: true
        )
        let result = try await TerminalProcess.run(command) { _ in }
        #expect(result.stdout.contains("tty"))
        #expect(result.stdout.contains("50 200"))
    }

    @Test("A prompt gets no input and fails at once", .timeLimit(.minutes(1)))
    func promptsGetNoInput() async throws {
        let command = ShellCommand(executable: "/bin/sh", arguments: ["-c", "read answer && echo got || echo eof"], usePTY: true)
        let result = try await TerminalProcess.run(command) { _ in }
        #expect(result.stdout.contains("eof"))
    }
}
