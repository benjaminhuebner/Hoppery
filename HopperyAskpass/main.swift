//
//  main.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.10.26.
//

import BrewCore
import BrewEngine
import Foundation

// hoppery-askpass: what Homebrew's `sudo -A` runs when Hoppery's helper is on ("Don't ask"). It prints the
// password on standard output and exits 0, or exits 1 when there is none (sudo then gives up).
//
// 1. The helper's kept password, unless it already failed for this sudo (sudo asks again after a wrong one).
// 2. Otherwise Hoppery's password dialog (AskpassHelper's script), unless Hoppery is closed (under
//    HopperyAgent nothing may ask). The helper keeps what was typed if the account accepts it, so a changed
//    password is asked for once.

let sudoProcess = getppid()
let temporary = URL(fileURLWithPath: NSTemporaryDirectory())
/// Touched when the kept password went to this sudo; recent means it failed.
let keptMarker = temporary.appending(path: "Hoppery-askpass-kept-\(sudoProcess)")

func isRecent(_ url: URL) -> Bool {
    guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
        return false
    }
    return Date.now.timeIntervalSince(date) < 120
}

func answer(_ password: String) -> Never {
    FileHandle.standardOutput.write(Data((password + "\n").utf8))
    exit(EXIT_SUCCESS)
}

let keptPasswordFailed = isRecent(keptMarker)
if !keptPasswordFailed, let kept = try? await PrivilegedHelper.send(.sudoPassword).password {
    FileManager.default.createFile(atPath: keptMarker.path, contents: nil)
    answer(kept)
}

let underAgent = ProcessTable.ancestors(of: getpid()).contains {
    ProcessTable.executablePath(of: $0)?.hasSuffix("/HopperyAgent") == true
}
guard !underAgent, let script = try? AskpassHelper.install() else { exit(EXIT_FAILURE) }

let dialog = Process()
dialog.executableURL = script
var environment = ProcessInfo.processInfo.environment
environment[AskpassHelper.sudoPIDVariable] = String(sudoProcess)
if keptPasswordFailed {
    environment[AskpassHelper.messageVariable] = "Your Mac password has changed. Enter it once more, and Hoppery remembers it."
}
dialog.environment = environment
let output = Pipe()
dialog.standardOutput = output
guard (try? dialog.run()) != nil else { exit(EXIT_FAILURE) }
let typed = output.fileHandleForReading.readDataToEndOfFile()
dialog.waitUntilExit()
guard dialog.terminationStatus == 0 else { exit(EXIT_FAILURE) }

var password = String(decoding: typed, as: UTF8.self)
if password.hasSuffix("\n") { password.removeLast() }
// Kept only if the account accepts it: a typo isn't remembered.
_ = try? await PrivilegedHelper.send(.storePassword(password))
answer(password)
