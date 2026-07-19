//
//  AdminRunner.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.07.26.
//

import Foundation
import Synchronization

/// Runs shell snippets with administrator privileges: through the helper when it is chosen and running
/// (`PrivilegedAccess`), otherwise with `sudo -A`, whose askpass program is Hoppery's own password dialog (with
/// Touch ID enabled, sudo offers it first).
///
/// `osascript … with administrator privileges` is only the fallback when no askpass program is available: its dialog
/// is titled "osascript", which looks like something else asking for the password.
public enum AdminRunner {
    /// The environment variable with the dialog's text, read by the askpass program (`AskpassHelper`).
    public static let askpassMessageVariable = "HOPPERY_ASKPASS_MESSAGE"

    /// The failure line after sudo refused three wrong passwords ("sudo: 3 incorrect password attempts").
    public static let passwordNotAccepted = "Your password wasn’t accepted. Try again."
    /// The failure line when a root script failed without a message of Hoppery's own.
    public static let stepFailed = "Couldn’t finish this step. Try again."

    private static let askpassProvider = Mutex<(@Sendable () -> URL?)?>(nil)

    /// Sets where the `SUDO_ASKPASS` program comes from (`AskpassHelper.forSudo()`, set by the app at launch).
    public static func setAskpass(_ provider: @escaping @Sendable () -> URL?) {
        askpassProvider.withLock { $0 = provider }
    }

    /// - Parameters:
    ///   - script: a POSIX shell snippet. Callers must quote every dynamic value with `ShellCommand.quote`.
    ///   - prompt: shown in the password dialog, e.g. "Hoppery wants to install Homebrew."
    /// - Throws: `BrewError.userCancelled` if the user dismisses the dialog; `.unsupported` in HopperyAgent when
    ///   only a password dialog could run it.
    @discardableResult
    public static func run(_ script: String, prompt: String, reporter: OperationReporter = .discard) async throws -> String {
        reporter.command("sudo /bin/sh -c \(ShellCommand.quote(script))")
        if PrivilegedAccess.runsScriptsWithHelper {
            do {
                return try await runWithHelper(script, reporter: reporter)
            } catch let error as BrewError {
                // Fall back only when the script never reached the helper: one that stopped while it worked
                // (`PrivilegedHelper.decodeReply`) may have run part of it, and running it again could do it twice.
                guard case .notFound = error else { throw error }
            }
        }
        guard PrivilegedAccess.isInteractive else {
            throw BrewError.unsupported("Couldn’t finish in the background because this step needs your password. It runs when you open Hoppery.")
        }
        if let askpass = askpassProvider.withLock({ $0 })?() {
            return try await runWithSudo(script, askpass: askpass, prompt: prompt, reporter: reporter)
        }
        let appleScript = "do shell script \(appleScriptString(script)) with prompt \(appleScriptString(prompt)) with administrator privileges"
        let result = try await ProcessRunner.run(ShellCommand(executable: "/usr/bin/osascript", arguments: ["-e", appleScript]))
        if result.succeeded { return result.stdout }
        if isUserCancel(stderr: result.stderr) { throw BrewError.userCancelled }
        throw failure(result, reporter: reporter)
    }

    /// `sudo -A -k`: asks every time (`-k` neither uses nor updates sudo's cached credentials, so nothing else Hoppery
    /// starts gets a free pass), shows Hoppery's dialog with `prompt`, and runs the script as root.
    private static func runWithSudo(_ script: String, askpass: URL, prompt: String,
                                    reporter: OperationReporter) async throws -> String {
        let result = try await ProcessRunner.run(sudoCommand(script, askpass: askpass, prompt: prompt))
        if result.succeeded { return result.stdout }
        if isSudoCancel(stderr: result.stderr) { throw BrewError.userCancelled }
        throw failure(result, reporter: reporter)
    }

    /// Reports the error lines and turns them into the failure the user reads.
    private static func failure(_ result: ProcessResult, reporter: OperationReporter) -> BrewError {
        let errors = result.stderr.split(whereSeparator: \.isNewline).map(String.init)
        errors.forEach { reporter.output($0, stream: .stderr) }
        return .commandFailed(command: "administrator command", exitCode: result.exitCode,
                              message: failureMessage(errorLines: errors), detail: result.lastErrorLine)
    }

    static func sudoCommand(_ script: String, askpass: URL, prompt: String) -> ShellCommand {
        ShellCommand(
            executable: "/usr/bin/sudo",
            arguments: ["-A", "-k", "--", "/bin/sh", "-c", script],
            environment: ShellEnvironment.base(extra: ["SUDO_ASKPASS": askpass.path, askpassMessageVariable: prompt])
        )
    }

    /// The askpass program exited without a password (Cancel): sudo says "no password was provided". After three wrong
    /// passwords it says "incorrect password attempts" instead, which is a failure, not a cancel.
    static func isSudoCancel(stderr: String) -> Bool {
        stderr.contains("no password was provided")
    }

    private static func runWithHelper(_ script: String, reporter: OperationReporter) async throws -> String {
        let reply = try await PrivilegedHelper.send(.runScript(script))
        let status = reply.exitCode ?? 1
        if status == 0 { return reply.output ?? "" }
        let errors = (reply.errorOutput ?? "").split(whereSeparator: \.isNewline).map(String.init)
        errors.forEach { reporter.output($0, stream: .stderr) }
        throw BrewError.commandFailed(command: "administrator command", exitCode: status,
                                      message: failureMessage(errorLines: errors),
                                      detail: errors.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    /// The failure line for a root script that failed. Its standard error is already in the output, the console and
    /// `technicalDescription`; the user reads only a sentence Hoppery wrote:
    /// - sudo refused the password three times: `passwordNotAccepted`;
    /// - the script's last line is one of Hoppery's own (they start with "Couldn’t": `DeveloperTools`,
    ///   `HomebrewInstaller`, `TrashMover`, `ScriptProcess`): that line;
    /// - anything else: `stepFailed`.
    static func failureMessage(errorLines: [String]) -> String {
        let lines = errorLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.contains(where: { $0.localizedCaseInsensitiveContains("incorrect password attempt") }) {
            return passwordNotAccepted
        }
        if let last = lines.last, last.hasPrefix("Couldn’t") { return last }
        return stepFailed
    }

    /// osascript ends a failed `do shell script` with " (<status>)"; a dismissed password dialog ends with "(-128)".
    /// The text before it is localized and a failing script can print anything, so only the trailing code counts.
    static func isUserCancel(stderr: String) -> Bool {
        stderr.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("(-128)")
    }

    /// `s` as an AppleScript string literal, with backslashes and quotes escaped.
    private static func appleScriptString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
