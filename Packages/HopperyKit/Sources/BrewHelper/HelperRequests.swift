//
//  HelperRequests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.10.26.
//

import BrewCore
import Foundation

/// Decides which part of Hoppery may make which request; `HelperServer` has already verified that the caller is
/// Hoppery's own signed code.
struct HelperRequests: Sendable {
    var vault: PasswordVault
    var chain: SudoChain
    var userName: @Sendable (uid_t) -> String?
    var verify: @Sendable (_ user: String, _ password: String) throws(AccountCheck.Failure) -> Void
    var runScript: @Sendable (String) -> ScriptResult

    struct ScriptResult: Sendable, Equatable {
        var status: Int32
        var output: String
        var errorOutput: String
    }

    typealias Reply = PrivilegedHelper.Reply

    /// - Parameters:
    ///   - caller: the signing identifier the connection is pinned to (`HelperServer`); nil for anything else.
    ///   - pid: the caller's process, for `SudoChain`.
    ///   - user: the caller's account.
    func handle(_ request: PrivilegedHelper.Request, caller: String?, pid: pid_t, user: uid_t) -> Reply {
        let isApp = caller == HopperyCode.appIdentifier
        let isAgent = caller == HopperyCode.agentIdentifier
        let isAskpass = caller == HopperyCode.askpassIdentifier

        switch request {
        case .status:
            return Reply(hasPassword: vault.hasPassword(for: user))

        case .runScript(let script):
            guard isApp || isAgent else { return .failure("Only Hoppery can ask its helper to run a step.") }
            let result = runScript(script)
            return Reply(exitCode: result.status, output: result.output, errorOutput: result.errorOutput)

        case .storePassword(let password):
            guard isApp || isAskpass else { return .failure("Only Hoppery can give its helper a password.") }
            guard let name = userName(user) else { return .failure(AccountCheck.Failure.unknownAccount.message) }
            do {
                try verify(name, password)
                try vault.store(password, for: user)
            } catch let failure as AccountCheck.Failure {
                return .failure(failure.message)
            } catch {
                return .failure("Couldn’t save the password. Try again.")
            }
            return Reply(hasPassword: true)

        case .forgetPassword:
            guard isApp else { return .failure("Only Hoppery can remove the saved password.") }
            vault.remove(for: user)
            return Reply(hasPassword: false)

        case .forgetAllPasswords:
            // Every account's: the helper goes away with Hoppery, so no password it kept is of use to anyone.
            guard isApp else { return .failure("Only Hoppery can remove the saved passwords.") }
            do {
                try vault.removeAll()
            } catch {
                return .failure("Couldn’t remove the saved passwords. \(error.localizedDescription)")
            }
            return Reply(hasPassword: false)

        case .sudoPassword:
            guard isAskpass, chain.allowsPassword(forAskpass: pid, user: user) else {
                return .failure("Hoppery’s helper gives the password only to steps Hoppery started.")
            }
            guard let password = vault.password(for: user) else {
                return .failure("Hoppery’s helper has no saved password for this account.")
            }
            return Reply(password: password)
        }
    }
}

/// Runs a shell script as root: `/bin/sh -c`, a fixed PATH and no inherited environment, within `limits`.
enum RootScript {
    static let limits = ScriptProcess.Limits(time: PrivilegedHelper.scriptTimeLimit, linger: .seconds(5))

    static func run(_ script: String, limits: ScriptProcess.Limits = limits) -> HelperRequests.ScriptResult {
        let result = ScriptProcess(
            executable: "/bin/sh", arguments: ["-c", script],
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"],
            currentDirectory: URL(fileURLWithPath: "/"), limits: limits
        ).runAndWait()
        var errorOutput = result.errorOutput
        func note(_ line: String) {
            if !errorOutput.isEmpty, !errorOutput.hasSuffix("\n") { errorOutput += "\n" }
            errorOutput += line + "\n"
        }
        switch result.ending {
        case .exited:
            return .init(status: result.status, output: result.output, errorOutput: errorOutput)
        case .timedOut:
            let seconds = Int(limits.time.components.seconds)
            let span = seconds >= 120 ? "\(seconds / 60) minutes" : "\(seconds) second\(seconds == 1 ? "" : "s")"
            note("Couldn’t finish because this step took longer than \(span).")
            return .init(status: 124, output: result.output, errorOutput: errorOutput)
        case .terminated:
            note("Couldn’t finish because this step was stopped.")
            return .init(status: 143, output: result.output, errorOutput: errorOutput)
        case .failedToStart:
            return .init(status: 127, output: "", errorOutput: errorOutput)
        }
    }
}
