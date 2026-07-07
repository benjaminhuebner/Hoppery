//
//  ShellCommand.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.07.26.
//

import Foundation

/// A command to execute. Always argv-based: never interpolate tokens into a shell string.
public struct ShellCommand: Sendable, Hashable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    public var currentDirectory: URL?
    /// The command wants a pseudo-terminal: tools then print live progress bars (Homebrew download progress,
    /// zerobrew indicatif bars), and stdout and stderr arrive merged. BrewEngine's `TerminalProcess` runs these
    /// commands. `ProcessRunner` only has pipes and doesn't read the flag.
    public var usePTY: Bool

    public init(executable: String, arguments: [String] = [], environment: [String: String] = ShellEnvironment.base(),
                currentDirectory: URL? = nil, usePTY: Bool = false) {
        self.executable = executable; self.arguments = arguments; self.environment = environment
        self.currentDirectory = currentDirectory; self.usePTY = usePTY
    }

    /// Shell-quoted command line for display ("expert mode") and logs.
    public var displayString: String {
        ([executable] + arguments).map(ShellCommand.quote).joined(separator: " ")
    }

    /// Display string using the tool's short name (e.g. `brew install --cask firefox`).
    public var shortDisplayString: String {
        ([URL(fileURLWithPath: executable).lastPathComponent] + arguments).map(ShellCommand.quote).joined(separator: " ")
    }

    public static func quote(_ s: String) -> String {
        if s.isEmpty { return "''" }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@%+=:,./-_"))
        if s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public struct ProcessResult: Sendable, Hashable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var succeeded: Bool { exitCode == 0 }

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode; self.stdout = stdout; self.stderr = stderr
    }

    /// Last non-empty stderr line (or stdout if stderr is empty). Useful as an error message.
    public var lastErrorLine: String? {
        let pick = stderr.isEmpty ? stdout : stderr
        return pick.split(whereSeparator: \.isNewline).map(String.init)
            .map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
    }
}

/// A chunk of process output, already split into lines and stripped of ANSI escapes.
public struct ProcessLine: Sendable, Hashable {
    public enum Stream: Sendable, Hashable { case stdout, stderr }
    public var text: String
    public var stream: Stream
    /// True when the line was terminated by a carriage return (an in-place redraw such as a progress bar).
    public var isRedraw: Bool
    public init(text: String, stream: Stream, isRedraw: Bool = false) {
        self.text = text; self.stream = stream; self.isRedraw = isRedraw
    }
}
