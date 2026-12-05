//
//  AdminRunner.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.07.26.
//

import Foundation
import Synchronization

/// Runs shell snippets as root: through the helper when it's on, otherwise `sudo -A` with Hoppery's password dialog.
/// `osascript … with administrator privileges` is only a fallback, since its dialog is titled "osascript".
public enum AdminRunner {
    /// The environment variable with the dialog's text, read by the askpass program (`AskpassHelper`).
    public static let askpassMessageVariable = "HOPPERY_ASKPASS_MESSAGE"

    /// The failure line after sudo refused three wrong passwords ("sudo: 3 incorrect password attempts").
    public static let passwordNotAccepted = String(localized: "Your password wasn’t accepted. Try again.",
                                                   bundle: #bundle)
    /// The failure line when a root script failed without a message of Hoppery's own.
    public static let stepFailed = String(localized: "Couldn’t finish this step. Try again.", bundle: #bundle)

    private static let askpassProvider = Mutex<(@Sendable () -> URL?)?>(nil)

    /// Sets where the `SUDO_ASKPASS` program comes from (`AskpassHelper.forSudo()`, set by the app at launch).
    public static func setAskpass(_ provider: @escaping @Sendable () -> URL?) {
        askpassProvider.withLock { $0 = provider }
    }

    /// - Parameter script: a POSIX shell snippet; quote every dynamic value with `ShellCommand.quote`.
    /// - Throws: `.userCancelled` when the dialog is dismissed; `.unsupported` in HopperyAgent when only a dialog
    ///   could run it.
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
            throw BrewError.unsupported(String(
                localized: "Couldn’t finish in the background because this step needs your password. It runs when you open Hoppery.",
                bundle: #bundle))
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
        return .commandFailed(command: commandName, exitCode: result.exitCode,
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
        throw BrewError.commandFailed(command: commandName, exitCode: status,
                                      message: failureMessage(errorLines: errors),
                                      detail: errors.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    /// The user-facing failure line for a root script: `passwordNotAccepted` after three refused passwords, the
    /// script's last line when it's one of Hoppery's own ("Couldn’t …"), otherwise `stepFailed`.
    static func failureMessage(errorLines: [String]) -> String {
        let lines = errorLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.contains(where: { $0.localizedCaseInsensitiveContains("incorrect password attempt") }) {
            return passwordNotAccepted
        }
        if let last = lines.last, last.hasPrefix("Couldn’t") { return PrivilegedHelper.shownFailure(last) ?? last }
        return stepFailed
    }

    /// A root script as the program that failed, at the start of expert mode's technical line.
    private static var commandName: String {
        String(localized: "administrator command", bundle: #bundle,
               comment: "Program name at the start of a technical error line: “%@ exited with 1: …”.")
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
