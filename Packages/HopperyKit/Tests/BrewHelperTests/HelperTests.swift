//
//  HelperTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.10.26.
//

@testable import BrewCore
@testable import BrewHelper
import Foundation
import Testing

/// A fake process tree: pid → (parent, executable, owner, is Hoppery).
private struct FakeProcesses {
    struct Entry { var parent: pid_t; var path: String; var owner: uid_t = 501; var isHoppery = false }
    var table: [pid_t: Entry]

    var chain: SudoChain {
        let table = table
        return SudoChain(parent: { table[$0]?.parent }, executablePath: { table[$0]?.path },
                         owner: { table[$0]?.owner }, isHoppery: { table[$0]?.isHoppery ?? false })
    }

    /// launchd → Hoppery (100) → brew (200) → ruby (300) → sudo (400) → askpass (500)
    static let hopperyUpdate = FakeProcesses(table: [
        100: Entry(parent: 1, path: "/Applications/Hoppery.app/Contents/MacOS/Hoppery", isHoppery: true),
        200: Entry(parent: 100, path: "/opt/homebrew/bin/brew"),
        300: Entry(parent: 200, path: "/opt/homebrew/Library/Homebrew/vendor/portable-ruby/current/bin/ruby"),
        400: Entry(parent: 300, path: "/usr/bin/sudo", owner: 0),
        500: Entry(parent: 400, path: "/Applications/Hoppery.app/Contents/MacOS/hoppery-askpass"),
    ])
}

@Suite("Helper: whose sudo gets the password")
struct SudoChainTests {
    @Test func sudoStartedByHopperyGetsIt() {
        #expect(FakeProcesses.hopperyUpdate.chain.allowsPassword(forAskpass: 500, user: 501))
    }

    @Test func anotherAccountsHopperyDoesNot() {
        #expect(!FakeProcesses.hopperyUpdate.chain.allowsPassword(forAskpass: 500, user: 502))
    }

    @Test func askpassRunDirectlyDoesNot() {
        // Some program (600) runs hoppery-askpass itself to read the password from its output.
        var processes = FakeProcesses.hopperyUpdate
        processes.table[600] = .init(parent: 1, path: "/Users/someone/evil")
        processes.table[700] = .init(parent: 600, path: "/Applications/Hoppery.app/Contents/MacOS/hoppery-askpass")
        #expect(!processes.chain.allowsPassword(forAskpass: 700, user: 501))
    }

    @Test func sudoStartedByAnotherProgramDoesNot() {
        // `sudo -A` with Hoppery's askpass, started by something that isn't Hoppery.
        var processes = FakeProcesses.hopperyUpdate
        processes.table[600] = .init(parent: 1, path: "/Users/someone/evil")
        processes.table[610] = .init(parent: 600, path: "/usr/bin/sudo", owner: 0)
        processes.table[620] = .init(parent: 610, path: "/Applications/Hoppery.app/Contents/MacOS/hoppery-askpass")
        #expect(!processes.chain.allowsPassword(forAskpass: 620, user: 501))
    }

    @Test func aFakeSudoDoesNot() {
        var processes = FakeProcesses.hopperyUpdate
        processes.table[400]?.path = "/tmp/sudo"
        #expect(!processes.chain.allowsPassword(forAskpass: 500, user: 501))
    }

    @Test func aLoopInTheTableEnds() {
        var processes = FakeProcesses.hopperyUpdate
        processes.table[100]?.isHoppery = false
        processes.table[100]?.parent = 300
        #expect(!processes.chain.allowsPassword(forAskpass: 500, user: 501))
    }
}

/// The requests of one part of Hoppery: `caller` is the identifier its connection is pinned to (`HelperServer`).
private struct Client {
    let requests: HelperRequests
    let caller: String?

    func handle(_ request: PrivilegedHelper.Request, from pid: pid_t, user: uid_t) -> HelperRequests.Reply {
        requests.handle(request, caller: caller, pid: pid, user: user)
    }
}

@Suite("Helper: who may ask what")
struct HelperRequestTests {
    private let keychain = InMemoryPasswordKeychain()

    private func requests(caller: String?, password: String = "right", processes: FakeProcesses = .hopperyUpdate,
                          scripts: @escaping @Sendable (String) -> HelperRequests.ScriptResult = { _ in .init(status: 0, output: "done", errorOutput: "") })
        -> Client {
        Client(requests: HelperRequests(
            vault: PasswordVault(keychain: keychain),
            chain: processes.chain,
            userName: { $0 == 501 ? "person" : nil },
            verify: { user, given throws(AccountCheck.Failure) in
                guard user == "person" else { throw .unknownAccount }
                guard given == password else { throw .wrongPassword }
            },
            runScript: scripts
        ), caller: caller)
    }

    @Test func onlyTheAppAndTheAgentRunScripts() {
        for caller in [HopperyCode.appIdentifier, HopperyCode.agentIdentifier] {
            let reply = requests(caller: caller).handle(.runScript("true"), from: 100, user: 501)
            #expect(reply.error == nil && reply.exitCode == 0 && reply.output == "done")
        }
        for caller in [HopperyCode.askpassIdentifier, nil] {
            let reply = requests(caller: caller).handle(.runScript("true"), from: 500, user: 501)
            #expect(reply.error != nil && reply.exitCode == nil)
        }
    }

    @Test func aPasswordIsKeptOnlyWhenTheAccountAcceptsIt() throws {
        let app = requests(caller: HopperyCode.appIdentifier)
        #expect(app.handle(.storePassword("wrong"), from: 100, user: 501).error == "That password isn’t correct. Try again.")
        #expect(app.handle(.status, from: 100, user: 501).hasPassword == false)

        #expect(app.handle(.storePassword("right"), from: 100, user: 501).hasPassword == true)
        #expect(app.handle(.status, from: 100, user: 501).hasPassword == true)
        // It is an item in the keychain under the account's number.
        #expect(keychain.accounts == ["501"])

        #expect(app.handle(.forgetPassword, from: 100, user: 501).hasPassword == false)
        #expect(app.handle(.status, from: 100, user: 501).hasPassword == false)
    }

    @Test func askpassGetsThePasswordOnlyUnderHopperysSudo() throws {
        _ = requests(caller: HopperyCode.appIdentifier).handle(.storePassword("right"), from: 100, user: 501)

        let askpass = requests(caller: HopperyCode.askpassIdentifier)
        #expect(askpass.handle(.sudoPassword, from: 500, user: 501).password == "right")

        // The app itself, or askpass outside Hoppery's sudo, get nothing.
        #expect(requests(caller: HopperyCode.appIdentifier).handle(.sudoPassword, from: 500, user: 501).password == nil)
        var processes = FakeProcesses.hopperyUpdate
        processes.table[100]?.isHoppery = false
        #expect(requests(caller: HopperyCode.askpassIdentifier, processes: processes)
            .handle(.sudoPassword, from: 500, user: 501).password == nil)
    }

    @Test func onlyTheAppForgetsAndOnlyItsPartsStore() {
        #expect(requests(caller: HopperyCode.agentIdentifier).handle(.forgetPassword, from: 100, user: 501).error != nil)
        #expect(requests(caller: HopperyCode.agentIdentifier).handle(.storePassword("right"), from: 100, user: 501).error != nil)
        #expect(requests(caller: HopperyCode.askpassIdentifier).handle(.storePassword("right"), from: 500, user: 501).hasPassword == true)
    }
}

@Suite("Helper: running scripts as root")
struct RootScriptTests {
    @Test func capturesBothOutputsAndTheStatus() {
        let result = RootScript.run("echo out; echo err >&2; exit 3")
        #expect(result == .init(status: 3, output: "out\n", errorOutput: "err\n"))
    }

    @Test func runsWithACleanEnvironment() {
        let result = RootScript.run("echo \"$PATH|$HOME|$DYLD_INSERT_LIBRARIES\"")
        #expect(result.output == "/usr/bin:/bin:/usr/sbin:/sbin||\n")
    }

    /// A program the script leaves running keeps the pipes open; the answer comes a few seconds after the script ends.
    @Test func doesNotWaitForWhatTheScriptLeftRunning() {
        let started = ContinuousClock.now
        let limits = ScriptProcess.Limits(time: .seconds(60), linger: .milliseconds(300))
        let result = RootScript.run("echo before; /bin/sleep 30 & echo after; exit 4", limits: limits)
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(result == .init(status: 4, output: "before\nafter\n", errorOutput: ""))
    }

    /// After the time limit the script's whole process group is stopped, and the caller gets an answer.
    @Test func stopsTheProcessGroupAfterTheTimeLimit() throws {
        let started = ContinuousClock.now
        let limits = ScriptProcess.Limits(time: .seconds(1), linger: .milliseconds(300))
        let result = RootScript.run("/bin/sleep 30 & echo $!; wait", limits: limits)
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(result.status == 124)
        #expect(result.errorOutput.hasSuffix("Couldn’t finish because this step took longer than 1 second.\n"))
        let child = try #require(pid_t(result.output.trimmingCharacters(in: .whitespacesAndNewlines)))
        // The background sleep was in the group, so it was stopped too (launchd reaps it a moment later).
        let gone = (0..<40).contains { _ in
            if kill(child, 0) != 0 { return true }
            usleep(50_000)
            return false
        }
        #expect(gone)
    }

    @Test func keepsOnlyTheEndOfAHugeOutput() {
        let limits = ScriptProcess.Limits(time: .seconds(60), linger: .seconds(1), outputBytes: 1000)
        let result = RootScript.run("/usr/bin/yes x | /usr/bin/head -c 3000000; echo last line", limits: limits)
        #expect(result.status == 0)
        #expect(result.output.utf8.count == 1000)
        #expect(result.output.hasSuffix("x\nlast line\n"))
    }
}

@Suite("Touch ID for sudo")
struct TouchIDSudoTests {
    @Test func recognizesAnActiveLine() {
        #expect(TouchIDSudo.isEnabled(in: "auth       sufficient     pam_tid.so\n"))
        #expect(TouchIDSudo.isEnabled(in: "auth optional /opt/homebrew/lib/pam/pam_reattach.so\nauth sufficient pam_tid.so # added by Hoppery\n"))
        #expect(!TouchIDSudo.isEnabled(in: "# sudo_local: local config file which survives system update\n#auth       sufficient     pam_tid.so\n"))
        #expect(!TouchIDSudo.isEnabled(in: ""))
    }

    @Test func scriptsTouchOnlyHopperysLine() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "pam-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "sudo_local").path
        try "#auth sufficient pam_tid.so\nauth optional pam_reattach.so\n".write(toFile: file, atomically: true, encoding: .utf8)

        // The scripts run as root in the app; here they run against a copy, without chown.
        func run(_ script: String) {
            let local = script.replacingOccurrences(of: TouchIDSudo.path, with: file)
                .replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
            #expect(RootScript.run(local).status == 0, "\(local)")
        }
        run(TouchIDSudo.enableScript)
        var contents = try String(contentsOfFile: file, encoding: .utf8)
        #expect(contents == "#auth sufficient pam_tid.so\nauth optional pam_reattach.so\n\(TouchIDSudo.line)\n")
        #expect(TouchIDSudo.isEnabled(in: contents))

        run(TouchIDSudo.enableScript)   // already on: unchanged
        #expect(try String(contentsOfFile: file, encoding: .utf8) == contents)

        run(TouchIDSudo.disableScript)
        contents = try String(contentsOfFile: file, encoding: .utf8)
        #expect(contents == "#auth sufficient pam_tid.so\nauth optional pam_reattach.so\n")
    }
}
