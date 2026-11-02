//
//  HelperServer.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.10.26.
//

import BrewCore
import Foundation
import os
import Synchronization
import XPC

/// HopperyHelper's main loop: listens on the helper's Mach service and answers requests (`HelperRequests`).
///
/// Every connection must come from Hoppery's own code, signed by the helper's own team, with one of Hoppery's
/// identifiers (app, agent, askpass). Which one is looked up once, when the connection arrives, and then pinned on
/// the connection as its code signing requirement: XPC checks each message's sender against it (by audit token, not
/// pid) and drops anything else before it arrives here. The caller's process and account come from the connection,
/// never from the message.
public enum HelperServer {
    private static let log = Logger(subsystem: HopperyCode.helperIdentifier, category: "server")

    public static func run() -> Never {
        guard let team = HopperyCode.teamIdentifier else {
            log.error("The helper isn't signed by a team; it can't check who calls it, so it doesn't start.")
            exit(EXIT_FAILURE)
        }
        let requests = HelperRequests(
            vault: .live,
            chain: .live(team: team),
            userName: { AccountCheck.userName(of: $0) },
            verify: { user, password throws(AccountCheck.Failure) in try AccountCheck.verify(user: user, password: password) },
            runScript: { RootScript.run($0) }
        )
        let clients = [HopperyCode.appIdentifier, HopperyCode.agentIdentifier, HopperyCode.askpassIdentifier]
        let lifetime = HelperLifetime(executable: HelperLifetime.executablePath)
        lifetime.startWatching(log: log)

        let listener = xpc_connection_create_mach_service(
            PrivilegedHelper.machServiceName, nil, UInt64(XPC_CONNECTION_MACH_SERVICE_LISTENER))
        xpc_connection_set_event_handler(listener) { incoming in
            guard xpc_get_type(incoming) == XPC_TYPE_CONNECTION else { return }
            // An updated Hoppery refuses this copy's answers (its file was replaced): take nothing, stop, and let
            // launchd start the new copy for the caller's next try (`PrivilegedHelper.send` tries once more).
            if lifetime.wasReplaced {
                log.info("Hoppery was replaced; this helper stops so the new one starts.")
                xpc_connection_cancel(incoming)
                lifetime.exitIfIdle()
                return
            }
            let connection = Connection(incoming)
            let callerPID = xpc_connection_get_pid(incoming)
            guard let caller = HopperyCode.signingIdentifier(ofProcess: callerPID, team: team, among: clients) else {
                log.error("Refused a connection from pid \(callerPID): it isn't Hoppery's own signed code.")
                xpc_connection_cancel(incoming)
                return
            }
            let pinned = HopperyCode.requirement(team: team, identifiers: [caller])
            guard pinned.withCString({ xpc_connection_set_peer_code_signing_requirement(incoming, $0) }) == 0 else {
                log.error("Refused a connection from pid \(callerPID): its code signing requirement couldn't be set.")
                xpc_connection_cancel(incoming)
                return
            }
            // Messages of one connection arrive one after another; a long script only holds up its own caller.
            xpc_connection_set_event_handler(incoming) { message in
                let peer = connection.object
                guard xpc_get_type(message) == XPC_TYPE_DICTIONARY,
                      let reply = xpc_dictionary_create_reply(message) else { return }
                let pid = xpc_connection_get_pid(peer)
                let user = xpc_connection_get_euid(peer)
                let answer: PrivilegedHelper.Reply
                lifetime.begin()
                defer { lifetime.end() }
                if let request = decodeRequest(message) {
                    answer = requests.handle(request, caller: caller, pid: pid, user: user)
                    log.info("\(describe(request), privacy: .public) from pid \(pid): \(answer.error ?? "ok", privacy: .public)")
                } else {
                    // A request this older copy can't read, from an updated Hoppery: it stops itself once replaced
                    // (`HelperLifetime`), and launchd starts the new one.
                    answer = .failure("Couldn’t use Hoppery’s helper. Quit Hoppery, open it again, then try again.")
                }
                if let data = try? JSONEncoder().encode(answer) {
                    data.withUnsafeBytes { bytes in
                        if let base = bytes.baseAddress {
                            xpc_dictionary_set_data(reply, PrivilegedHelper.replyKey, base, bytes.count)
                        }
                    }
                }
                xpc_connection_send_message(peer, reply)
            }
            xpc_connection_activate(incoming)
        }
        xpc_connection_activate(listener)
        log.info("Hoppery's helper is listening.")
        dispatchMain()
    }

    /// An XPC connection, which may be used from any thread (Swift can't tell).
    private struct Connection: @unchecked Sendable {
        let object: xpc_connection_t
        init(_ object: xpc_connection_t) { self.object = object }
    }

    private static func decodeRequest(_ message: xpc_object_t) -> PrivilegedHelper.Request? {
        var length = 0
        guard let bytes = xpc_dictionary_get_data(message, PrivilegedHelper.requestKey, &length) else { return nil }
        return try? JSONDecoder().decode(PrivilegedHelper.Request.self, from: Data(bytes: bytes, count: length))
    }

    /// For the log: the kind of request, never its contents (scripts can name files, passwords are passwords).
    private static func describe(_ request: PrivilegedHelper.Request) -> String {
        switch request {
        case .status: "status"
        case .runScript: "runScript"
        case .storePassword: "storePassword"
        case .forgetPassword: "forgetPassword"
        case .forgetAllPasswords: "forgetAllPasswords"
        case .sudoPassword: "sudoPassword"
        }
    }
}

/// When the helper stops by itself. After Hoppery was replaced by a new version, this process still runs the old
/// copy, whose signature no longer matches the file on disk, so Hoppery drops its answers. So the helper watches its
/// own file and stops as soon as nothing runs; launchd starts the new copy on the next request (the plist has
/// MachServices and no KeepAlive).
final class HelperLifetime: Sendable {
    private struct State {
        var running = 0
        var replaced = false
    }

    private let executable: String?
    private let identity: FileIdentity?
    private let state = Mutex(State())
    private let timer = Mutex<DispatchSourceTimer?>(nil)

    init(executable: String?) {
        self.executable = executable
        self.identity = executable.flatMap(FileIdentity.init(path:))
    }

    /// This process's executable, as launchd started it (the app's Contents/MacOS/HopperyHelper).
    static var executablePath: String? {
        Bundle.main.executableURL?.resolvingSymlinksInPath().path
    }

    /// The file at the helper's path is no longer the one this process was started from (or is gone).
    var wasReplaced: Bool {
        if state.withLock({ $0.replaced }) { return true }
        guard let executable, let identity else { return false }
        guard FileIdentity(path: executable) == identity else {
            state.withLock { $0.replaced = true }
            return true
        }
        return false
    }

    func begin() { state.withLock { $0.running += 1 } }
    func end() { state.withLock { $0.running -= 1 } }

    /// Stops the process when it was replaced and nothing runs. Decided under the lock, so no request starts in
    /// between.
    func exitIfIdle() {
        let replaced = wasReplaced
        state.withLock { state in
            if replaced, state.running == 0 { exit(EXIT_SUCCESS) }
        }
    }

    /// Looks every few seconds, so the old copy is usually gone before the updated Hoppery asks.
    func startWatching(log: Logger) {
        let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        source.schedule(deadline: .now() + .seconds(5), repeating: .seconds(5), leeway: .seconds(1))
        source.setEventHandler { [self] in
            guard wasReplaced else { return }
            log.info("Hoppery was replaced; this helper stops once it's idle so the new one starts.")
            exitIfIdle()
        }
        source.activate()
        timer.withLock { $0 = source }
    }
}

/// A file's device and inode: a new copy at the same path has another inode.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t

    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
    }
}
