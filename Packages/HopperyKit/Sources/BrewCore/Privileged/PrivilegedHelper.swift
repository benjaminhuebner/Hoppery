//
//  PrivilegedHelper.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import Foundation
import Synchronization
import XPC

/// The messages between Hoppery and its root helper (a launchd daemon on a Mach service), and the client side: one
/// JSON `request` and `reply` per XPC message, each side checking the other's code signature (`HopperyCode`).
public enum PrivilegedHelper {
    public static let machServiceName = "com.benjaminhuebner.Hoppery.helper"
    /// The launchd plist in `Hoppery.app/Contents/Library/LaunchDaemons`.
    public static let plistName = "com.benjaminhuebner.Hoppery.helper.plist"
    /// Where the helper keeps the passwords: one item per account under `passwordService` (`PasswordVault`).
    public static let passwordKeychain = URL(fileURLWithPath: "/Library/Keychains/System.keychain")
    public static let passwordService = HopperyCode.helperIdentifier

    /// The XPC dictionary keys of the JSON payloads.
    public static let requestKey = "request"
    public static let replyKey = "reply"

    public enum Request: Codable, Sendable, Equatable {
        /// Is the helper there, and does it keep a password for the caller's account?
        case status
        /// Runs `/bin/sh -c script` as root. Hoppery and HopperyAgent only.
        case runScript(String)
        /// Keeps the caller's password, after checking it against the caller's account (an administrator).
        case storePassword(String)
        case forgetPassword
        /// Removes every account's kept password: Hoppery is being uninstalled (`SelfUninstallStep.savedPassword`).
        /// Hoppery only.
        case forgetAllPasswords
        /// The kept password, for `sudo`. hoppery-askpass only, and only when the `sudo` asking was started by
        /// Hoppery or HopperyAgent.
        case sudoPassword
    }

    public struct Reply: Codable, Sendable, Equatable {
        /// Set when the request was refused or failed; the other fields are then empty.
        public var error: String?
        public var hasPassword: Bool?
        public var exitCode: Int32?
        public var output: String?
        public var errorOutput: String?
        public var password: String?

        public init(error: String? = nil, hasPassword: Bool? = nil, exitCode: Int32? = nil, output: String? = nil,
                    errorOutput: String? = nil, password: String? = nil) {
            self.error = error; self.hasPassword = hasPassword
            self.exitCode = exitCode; self.output = output; self.errorOutput = errorOutput; self.password = password
        }

        public static func failure(_ message: String) -> Reply { Reply(error: message) }
    }

    /// The longest the helper lets a script run before it stops the script's process group. Generous: an installer
    /// package can take many minutes.
    public static let scriptTimeLimit: Duration = .seconds(60 * 60)

    /// How long Hoppery waits for an answer. The helper stops a script on its own (`scriptTimeLimit`) and still
    /// answers, so this only ends the wait for a helper that never answers.
    static func timeLimit(for request: Request) -> Duration {
        if case .runScript = request { return scriptTimeLimit + .seconds(120) }
        return .seconds(60)
    }

    /// Sends one request and waits for the answer. Cancelling stops waiting at once; a started script runs on.
    /// - Throws: `.unsupported` without a team signature; `.notFound` only when nothing reached the helper;
    ///   `.commandFailed` when it refused or stopped mid-script; `.timedOut` when it didn't answer in time.
    public static func send(_ request: Request) async throws -> Reply {
        do {
            return try await sendOnce(request)
        } catch BrewError.notFound {
            // Right after an update the old helper turns the connection away and stops (`HelperLifetime`);
            // launchd starts the new one for a second try.
            try await Task.sleep(for: .seconds(1))
            return try await sendOnce(request)
        }
    }

    private static func sendOnce(_ request: Request) async throws -> Reply {
        guard let team = HopperyCode.teamIdentifier else {
            throw BrewError.unsupported(String(
                localized: "Couldn’t use Hoppery’s helper because this copy of Hoppery isn’t signed.", bundle: #bundle))
        }
        let payload = try JSONEncoder().encode(request)
        let connection = xpc_connection_create_mach_service(
            machServiceName, nil, UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED))
        xpc_connection_set_event_handler(connection) { _ in }
        // Talk only to the helper this team signed, never to whatever else registered the name.
        let requirement = HopperyCode.requirement(team: team, identifiers: [HopperyCode.helperIdentifier])
        guard requirement.withCString({ xpc_connection_set_peer_code_signing_requirement(connection, $0) }) == 0 else {
            xpc_connection_cancel(connection)
            throw BrewError.unsupported(String(
                localized: "Couldn’t use Hoppery’s helper because its signature couldn’t be checked.", bundle: #bundle))
        }
        xpc_connection_activate(connection)
        let handle = Connection(connection)
        let waiter = ReplyWaiter()
        let deadline = DispatchWorkItem {
            waiter.resume(with: .failure(BrewError.timedOut(helperName)))
            handle.cancel()
        }
        defer {
            deadline.cancel()
            handle.cancel()
        }

        let message = xpc_dictionary_create(nil, nil, 0)
        payload.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress { xpc_dictionary_set_data(message, requestKey, base, bytes.count) }
        }
        let reply = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard waiter.start(continuation) else { return }
                let seconds = Int(timeLimit(for: request).components.seconds)
                DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds), execute: deadline)
                // Cancelling the connection (on cancellation or the time limit) answers this handler with
                // XPC_ERROR_CONNECTION_INVALID; the waiter has been resumed by then and ignores it.
                xpc_connection_send_message_with_reply(handle.object, message, nil) { answer in
                    waiter.resume(with: decodeReply(answer).mapError { $0 as Error })
                }
            }
        } onCancel: {
            waiter.resume(with: .failure(CancellationError()))
            handle.cancel()
        }
        if let error = reply.error {
            throw BrewError.commandFailed(command: helperCommand, exitCode: 1,
                                          message: shownFailure(error) ?? AdminRunner.stepFailed, detail: error)
        }
        return reply
    }

    /// An XPC connection, which may be used from any thread (Swift can't tell), cancelled at most once.
    private final class Connection: @unchecked Sendable {
        let object: xpc_connection_t
        private let cancelled = Atomic(false)
        init(_ object: xpc_connection_t) { self.object = object }

        func cancel() {
            if !cancelled.exchange(true, ordering: .acquiringAndReleasing) { xpc_connection_cancel(object) }
        }
    }

    /// Resumes the wait for one answer exactly once, whichever comes first: the answer, cancellation or the time
    /// limit. A result that arrives before the wait began (the task was already cancelled) is kept for it.
    final class ReplyWaiter: Sendable {
        private struct State {
            var continuation: CheckedContinuation<Reply, Error>?
            var early: Result<Reply, Error>?
            var done = false
        }

        private let state = Mutex(State())

        /// Begins waiting. Returns false when a result was already there; the continuation is resumed with it.
        func start(_ continuation: CheckedContinuation<Reply, Error>) -> Bool {
            let early: Result<Reply, Error>? = state.withLock { s in
                guard let early = s.early else {
                    s.continuation = continuation
                    return nil
                }
                s.done = true
                s.early = nil
                return early
            }
            guard let early else { return true }
            continuation.resume(with: early)
            return false
        }

        func resume(with result: Result<Reply, Error>) {
            let continuation: CheckedContinuation<Reply, Error>? = state.withLock { s in
                guard !s.done else { return nil }
                guard let continuation = s.continuation else {
                    if s.early == nil { s.early = result }
                    return nil
                }
                s.done = true
                s.continuation = nil
                return continuation
            }
            continuation?.resume(with: result)
        }
    }

    /// The answer, or why there is none. Only `XPC_ERROR_CONNECTION_INVALID` means the request never reached the
    /// helper, so only that one lets `AdminRunner` fall back to the password dialog. After
    /// `XPC_ERROR_CONNECTION_INTERRUPTED` the script may be half done, and running it again could do its work twice.
    static func decodeReply(_ answer: xpc_object_t) -> Result<Reply, BrewError> {
        guard xpc_get_type(answer) == XPC_TYPE_DICTIONARY else {
            if answer === XPC_ERROR_CONNECTION_INVALID { return .failure(.notFound(helperName)) }
            let message = if answer === XPC_ERROR_CONNECTION_INTERRUPTED {
                String(localized: "Couldn’t finish because Hoppery’s helper stopped. Try again.", bundle: #bundle)
            } else if answer === XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT {
                String(localized: "Couldn’t use Hoppery’s helper because it isn’t signed by Hoppery’s developer.",
                       bundle: #bundle)
            } else {
                String(localized: "Couldn’t reach Hoppery’s helper. Try again.", bundle: #bundle)
            }
            return .failure(.commandFailed(command: helperCommand, exitCode: 1, message: message))
        }
        var length = 0
        guard let bytes = xpc_dictionary_get_data(answer, replyKey, &length),
              let reply = try? JSONDecoder().decode(Reply.self, from: Data(bytes: bytes, count: length)) else {
            let message = String(localized: "Couldn’t read the answer from Hoppery’s helper. Try again.", bundle: #bundle)
            return .failure(.commandFailed(command: helperCommand, exitCode: 1, message: message))
        }
        return .success(reply)
    }

    /// Hoppery's helper in an error message ("Couldn’t find …", "… took too long").
    static var helperName: String {
        String(localized: "Hoppery’s helper", bundle: #bundle,
               comment: "Noun phrase inside error messages, such as “Couldn’t find %@.”")
    }

    /// The helper as the program that failed, at the start of expert mode's technical line ("… exited with 1: …").
    static var helperCommand: String {
        String(localized: "Hoppery helper", bundle: #bundle,
               comment: "Program name at the start of a technical error line: “%@ exited with 1: …”.")
    }

    /// The helper has no strings of its own and answers in English: the answers a person can meet, in the language
    /// Hoppery shows (keep in step with BrewHelper). Nil for any other text.
    static func shownFailure(_ text: String) -> String? {
        switch text {
        case "Couldn’t find your account on this Mac.":
            String(localized: "Couldn’t find your account on this Mac.", bundle: #bundle)
        case "That password isn’t correct. Try again.":
            String(localized: "That password isn’t correct. Try again.", bundle: #bundle)
        case "Couldn’t save the password because your account isn’t allowed to make changes to this Mac. "
            + "Ask the person who manages it.":
            String(
                localized: "Couldn’t save the password because your account isn’t allowed to make changes to this Mac. Ask the person who manages it.",
                bundle: #bundle)
        case "Couldn’t save the password. Try again.":
            String(localized: "Couldn’t save the password. Try again.", bundle: #bundle)
        case "Couldn’t use Hoppery’s helper. Quit Hoppery, open it again, then try again.":
            String(localized: "Couldn’t use Hoppery’s helper. Quit Hoppery, open it again, then try again.",
                   bundle: #bundle)
        case "Couldn’t start this step. Try again.":
            String(localized: "Couldn’t start this step. Try again.", bundle: #bundle)
        case "Couldn’t finish because this step was stopped.":
            String(localized: "Couldn’t finish because this step was stopped.", bundle: #bundle)
        case let line where line.hasPrefix("Couldn’t finish because this step took longer than "):
            String(localized: "Couldn’t finish because this step took longer than \(scriptTimeLimit.components.seconds / 60) minutes.",
                   bundle: #bundle)
        default:
            nil
        }
    }
}
