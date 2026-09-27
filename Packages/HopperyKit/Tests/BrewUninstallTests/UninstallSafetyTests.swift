//
//  UninstallSafetyTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.09.26.
//

import BrewCore
import Foundation
import Testing
@testable import BrewUninstall

/// Apple's and macOS's own folders and files are never removed; below such a folder only the app's own files are.
@Suite("macOS's own items")
struct SystemItemTests {
    private let example = UninstallOwnership(bundleIdentifier: "com.example.app", appName: "Example")
    private let other = UninstallOwnership(bundleIdentifier: "com.other.app", appName: "Other")

    /// Creates the item: `~/` paths in the sandbox's home, `/Library/` paths in its system Library.
    private func create(_ path: String, in box: Sandbox) throws -> (declared: String, url: URL) {
        if path.hasPrefix("~/") { return (path, try box.file(String(path.dropFirst(2)))) }
        let url = try box.file(String(path.dropFirst("/Library/".count)), in: box.systemLibrary)
        return (url.path, url)
    }

    @Test(arguments: [
        "~/Library/Caches/com.apple.Safari",
        "~/Library/Group Containers/group.com.apple.notes",
        "~/Library/Application Support/Dock",
        "~/Library/Application Support/AddressBook/Sources",
        "/Library/Preferences/SystemConfiguration/preferences.plist",
    ])
    func refused(_ path: String) throws {
        let box = try Sandbox()
        let item = try create(path, in: box)
        #expect(throws: UninstallPathError.systemItem(item.declared)) { try box.validator.resolve(item.declared) }
        #expect(throws: UninstallPathError.systemItem(item.declared)) { try box.validator.resolve(item.declared, owner: example) }
        #expect(throws: UninstallPathError.systemItem(item.url.path)) { try box.validator.validateExisting(item.url) }
    }

    /// Names that only resemble Apple's or macOS's.
    @Test(arguments: [
        "~/Library/Caches/com.example.app",
        "~/Library/Caches/com.applesauce.app",
        "~/Library/Application Support/Docker",
        "~/Library/Group Containers/ABCDE12345.com.example.app",
    ])
    func allowed(_ path: String) throws {
        let box = try Sandbox()
        #expect(try box.validator.resolve(create(path, in: box).declared).count == 1)
    }

    @Test func wildcardsSkipMacOSItems() throws {
        let box = try Sandbox()
        for name in ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.example.Safari"] {
            try box.folder("Library/Caches/\(name)")
        }
        #expect(try box.validator.resolve("~/Library/Caches/*.Safari*").map(\.url.lastPathComponent) == ["com.example.Safari"])
        try box.folder("Library/Application Support/Dock")
        try box.folder("Library/Application Support/DockMate")
        #expect(try box.validator.resolve("~/Library/Application Support/Dock*").map(\.url.lastPathComponent) == ["DockMate"])
        // Below a macOS folder each match has to name the app, not only the pattern.
        try box.file("Library/Logs/DiagnosticReports/Example_2026-01-01-120000_Mac.crash")
        try box.file("Library/Logs/DiagnosticReports/Examples_2026-01-01-120000_Mac.crash")
        let reports = "~/Library/Logs/DiagnosticReports/Example*.crash"
        #expect(try box.validator.resolve(reports, owner: example).map(\.url.lastPathComponent)
                == ["Example_2026-01-01-120000_Mac.crash"])
        #expect(throws: UninstallPathError.systemItem(reports)) { try box.validator.resolve(reports) }
    }

    /// The Trash step takes the app's own file in a macOS folder, and refuses it for another app.
    @Test func theTrashStepKnowsTheApp() async throws {
        let box = try Sandbox()
        let target = try box.file("target", in: box.root)
        let folder = try box.folder("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")
        // A link: moving it removes the link and leaves the real Trash alone.
        let list = folder.appending(path: "com.example.app.sfl3")
        try FileManager.default.createSymbolicLink(at: list, withDestinationURL: target)
        let items = [LeftoverItem(url: list, kind: .applicationSupport)]
        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary) { _ in false }

        await #expect(throws: BrewError.unsupported("Couldn’t move some files to the Trash.")) {
            try await scanner.moveToTrash(items, bundleIdentifier: "com.other.app", appName: "Other", reporter: .discard)
        }
        #expect(FileProbe.isSymbolicLink(list.path))
        try await scanner.moveToTrash(items, bundleIdentifier: "com.example.app", appName: "Example", reporter: .discard)
        #expect(!FileProbe.exists(list.path))
        #expect(FileManager.default.fileExists(atPath: target.path))
    }
}

/// What the user reads when items stay behind: one line, the next step once.
@Suite("Trash failure line")
struct TrashFailureLineTests {
    private func outcome(_ failures: [String], blocked: Bool = false) -> TrashMover.UserOutcome {
        var outcome = TrashMover.UserOutcome()
        outcome.failures = failures
        outcome.blockedByMacOS = blocked
        return outcome
    }

    @Test func oneItemKeepsItsOwnLine() {
        let line = "Couldn’t move “Cache.db” to the Trash. Try again, or drag it to the Trash in Finder."
        #expect(TrashMover.failureMessage(outcome([line]), adminFailure: nil) == line)
        #expect(TrashMover.failureMessage(outcome([]), adminFailure: nil) == nil)
    }

    @Test func severalItemsAreCountedOnce() {
        let lines = (1...5).map { "Couldn’t move “\($0).plist” to the Trash. Try again, or drag it to the Trash in Finder." }
        #expect(TrashMover.failureMessage(outcome(lines), adminFailure: nil) == "Couldn’t move 5 items to the Trash. Try again.")
        let blocked = TrashMover.failureMessage(outcome(lines, blocked: true), adminFailure: nil) ?? ""
        #expect(blocked == "Couldn’t move 5 items to the Trash. Allow Hoppery in System Settings → Privacy & Security → App Management, then try again.")
        #expect(blocked.components(separatedBy: "App Management").count == 2, "the instruction once")
    }

    @Test func aRefusedPasswordIsTheReason() {
        let password = AdminRunner.passwordNotAccepted
        #expect(TrashMover.failureMessage(outcome(["Couldn’t move “a” to the Trash. Try again."]), adminFailure: password) == password)
        #expect(TrashMover.failureMessage(outcome(["x", "y"]), adminFailure: password)
                == "Couldn’t move 2 items to the Trash. Your password wasn’t accepted. Try again.")
    }

    @Test func macOSText() {
        let error = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "“Cache.db” couldn’t be moved to the Trash because …"])
        #expect(FileErrors.describe(error, trashing: "/Users/me/Library/Caches/Cache.db").brewMessage
                == "Couldn’t move “Cache.db” to the Trash. Try again, or drag it to the Trash in Finder.")
        let blocked = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        #expect(FileErrors.describe(blocked, trashing: "/Applications/Foo.app").brewMessage
                == "Couldn’t move “Foo.app” to the Trash because macOS blocked it. Allow Hoppery in System Settings → Privacy & Security → App Management, then try again.")
    }
}
