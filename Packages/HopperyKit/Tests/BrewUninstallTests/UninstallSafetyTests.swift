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

    /// The app's recent-documents list and crash reports sit in macOS's folders but are its own.
    @Test(arguments: [
        "~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.example.app.sfl3",
        "~/Library/Logs/DiagnosticReports/Example_2026-01-01-120000_Mac.crash",
    ])
    func theAppsOwnFilesInMacOSFolders(_ path: String) throws {
        let box = try Sandbox()
        let item = try create(path, in: box)
        #expect(try box.validator.resolve(item.declared, owner: example).count == 1)
        _ = try box.validator.validateExisting(item.url, owner: example)
        #expect(throws: UninstallPathError.systemItem(item.declared)) { try box.validator.resolve(item.declared, owner: other) }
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

    /// An app with an Apple id: neither the scan lists Apple's items nor does the Trash step take one handed to it.
    @Test func leftoversNeverIncludeMacOSItems() async throws {
        let box = try Sandbox()
        let cache = try box.folder("Library/Caches/com.apple.example")
        try box.file("Library/Preferences/com.apple.example.plist")
        try box.folder("Library/Application Support/Example")
        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary) { _ in false }
        let items = await scanner.scan(bundleIdentifier: "com.apple.example", appName: "Example",
                                       declaredPaths: ["~/Library/Caches/com.apple.example*"])
        #expect(items.map(\.url.lastPathComponent) == ["Example"])

        await #expect(throws: BrewError.unsupported("Couldn’t move some files to the Trash.")) {
            try await scanner.moveToTrash([LeftoverItem(url: cache, kind: .caches)], bundleIdentifier: "com.apple.example",
                                          appName: "Example", reporter: .discard)
        }
        #expect(FileManager.default.fileExists(atPath: cache.path))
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

/// The Trash step takes an app bundle without the path validator only in an Applications folder or one folder below.
@Suite("App bundles in the Trash step")
struct AppBundleTrashTests {
    @Test func appsAnywhereElseGoThroughTheValidator() async throws {
        let box = try Sandbox()
        // Links named like apps: whatever the step does, it removes a link and never reaches the real Trash.
        let target = try box.folder("outside/Tool.app", in: box.root)
        let deep = try box.folder("Applications/Tools/More").appending(path: "Tool.app")
        let documents = box.home.appending(path: "Documents/Tool.app")
        let inApplications = try box.folder("Applications/Tools").appending(path: "Tool.app")
        for link in [deep, documents, inApplications] {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        }
        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary) { _ in false }

        let refused = [deep, documents].map { LeftoverItem(url: $0, kind: .other) }
        await #expect(throws: BrewError.unsupported("Couldn’t move some files to the Trash.")) {
            try await scanner.moveToTrash(refused, bundleIdentifier: "com.example.tool", appName: "Tool", reporter: .discard)
        }
        #expect(FileProbe.isSymbolicLink(deep.path) && FileProbe.isSymbolicLink(documents.path))

        // One folder below ~/Applications the bundle is taken as it is.
        try await scanner.moveToTrash([LeftoverItem(url: inApplications, kind: .other)], bundleIdentifier: "com.example.tool",
                                      appName: "Tool", reporter: .discard)
        #expect(!FileProbe.exists(inApplications.path))
        #expect(FileManager.default.fileExists(atPath: target.path))
    }
}

/// The root script that moves items into the Trash checks everything again right before each move. Here it runs as
/// the current user on a sandbox, which exercises the same checks.
@Suite("Moving to the Trash as root")
struct AdminTrashScriptTests {
    private struct Box {
        let sandbox: Sandbox
        let trash: URL
        let mover: TrashMover
        let item: URL

        init(_ name: String = #function) throws {
            sandbox = try Sandbox(name)
            trash = try sandbox.folder(".Trash")
            mover = TrashMover(homeDirectory: sandbox.home)
            item = try sandbox.file("Library/Caches/com.example.app/Cache.db")
        }

        /// Runs the script; returns its exit status and standard error.
        func run(_ urls: [URL]) async throws -> (status: Int32, errors: String) {
            try await run(script: mover.adminScript(for: urls))
        }

        func run(script lines: [String]) async throws -> (status: Int32, errors: String) {
            let file = sandbox.root.appending(path: "trash-\(UUID().uuidString).sh")
            try Data(lines.joined(separator: "\n").utf8).write(to: file)
            let result = try await ProcessRunner.run(ShellCommand(executable: "/bin/sh", arguments: [file.path]))
            return (result.exitCode, result.stderr)
        }
    }

    @Test func movesAnItemIntoTheTrash() async throws {
        let box = try Box()
        let folder = box.item.deletingLastPathComponent()
        let outcome = try await box.run([folder])
        #expect(outcome.status == 0, "\(outcome.errors)")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(FileManager.default.fileExists(atPath: box.trash.appending(path: "com.example.app/Cache.db").path))
    }

    /// Something appears at the chosen name while the password dialog is open, here a link to another folder: the
    /// item is neither moved into the link's target nor over it.
    @Test func neverMovesOntoSomethingThatAppeared() async throws {
        let box = try Box()
        let elsewhere = try box.sandbox.folder("elsewhere", in: box.sandbox.root)
        let lines = box.mover.adminScript(for: [box.item])
        try FileManager.default.createSymbolicLink(at: box.trash.appending(path: "Cache.db"), withDestinationURL: elsewhere)
        let outcome = try await box.run(script: lines)
        #expect(outcome.status == 1)
        #expect(outcome.errors.contains("Couldn’t move “Cache.db” to the Trash because something with its name is already there."))
        #expect(!outcome.errors.contains(box.sandbox.root.path), "the failure line names the item, not its path")
        #expect(FileManager.default.fileExists(atPath: box.item.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    /// The item's folder is swapped for a link to another folder holding a file of the same name: that file stays.
    @Test func refusesWhenTheItemsFolderBecameALink() async throws {
        let box = try Box()
        let folder = box.item.deletingLastPathComponent()
        let lines = box.mover.adminScript(for: [box.item])
        let decoy = try box.sandbox.file("decoy/Cache.db", in: box.sandbox.root)
        try FileManager.default.moveItem(at: folder, to: folder.deletingLastPathComponent().appending(path: "moved"))
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: decoy.deletingLastPathComponent())
        let outcome = try await box.run(script: lines)
        #expect(outcome.status == 1)
        #expect(outcome.errors.contains("Couldn’t move “Cache.db” to the Trash because it changed after Hoppery checked it."))
        #expect(FileManager.default.fileExists(atPath: decoy.path))
    }

    @Test func refusesWhenTheTrashBecameALink() async throws {
        let box = try Box()
        let elsewhere = try box.sandbox.folder("elsewhere", in: box.sandbox.root)
        let lines = box.mover.adminScript(for: [box.item])
        try FileManager.default.removeItem(at: box.trash)
        try FileManager.default.createSymbolicLink(at: box.trash, withDestinationURL: elsewhere)
        let outcome = try await box.run(script: lines)
        #expect(outcome.status == 1)
        #expect(outcome.errors.contains("Couldn’t move “Cache.db” to the Trash because the Trash folder changed after Hoppery checked it."))
        #expect(FileManager.default.fileExists(atPath: box.item.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func oneRefusedItemDoesNotStopTheOthers() async throws {
        let box = try Box()
        let other = try box.sandbox.file("Library/Logs/Example.log")
        let lines = box.mover.adminScript(for: [box.item, other])
        try Data("x".utf8).write(to: box.trash.appending(path: "Cache.db"))
        let outcome = try await box.run(script: lines)
        #expect(outcome.status == 1)
        #expect(FileManager.default.fileExists(atPath: box.item.path))
        #expect(!FileManager.default.fileExists(atPath: other.path))
        #expect(try String(contentsOf: box.trash.appending(path: "Cache.db"), encoding: .utf8) == "x")
        // The last line is Hoppery's own sentence ("Couldn’t …"), so AdminRunner shows it as the failure line.
        let lastLine = outcome.errors.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        #expect(lastLine.hasPrefix("Couldn’t move “Cache.db” to the Trash"))
        #expect(TrashMover.scriptFailure(lastLine) == lastLine)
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

    /// The root script prints English; its own reasons are shown, any other line of it isn't a failure line.
    @Test func theRootScriptsReasonsAreShown() {
        for reason in ["it changed after Hoppery checked it", "the Trash folder changed after Hoppery checked it",
                       "something with its name is already there"] {
            let line = "Couldn’t move “Cache.db” to the Trash because \(reason). Try again."
            #expect(TrashMover.scriptFailure(line) == line)
        }
        let unknown = "Couldn’t move “Cache.db” to the Trash because of something new. Try again."
        #expect(TrashMover.scriptFailure(unknown) == unknown, "a reason without a translation is shown as it is")
        #expect(TrashMover.scriptFailure("mv: rename Cache.db: Operation not permitted") == nil)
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

/// Another app's container: macOS lets nobody move the container itself, only what is in it.
@Suite("Moving a container's contents to the Trash")
struct ContainerTrashTests {
    private func container(in sandbox: Sandbox, id: String = "com.example.app") throws -> URL {
        let folder = try sandbox.folder("Library/Containers/\(id)")
        _ = try sandbox.file("Library/Containers/\(id)/\(TrashMover.containerMetadataName)")
        _ = try sandbox.file("Library/Containers/\(id)/Data/Library/Preferences/\(id).plist")
        return folder
    }

    @Test func theContentsGoToTheTrashAndTheShellStays() throws {
        let sandbox = try Sandbox()
        let trash = try sandbox.folder(".Trash")
        let desktop = try sandbox.folder("Desktop")
        let kept = try sandbox.file("Desktop/Notes.txt")
        let container = try container(in: sandbox)
        // Every container links to the user's Desktop: the link is moved, never followed.
        try FileManager.default.createSymbolicLink(at: container.appending(path: "Data/Desktop"), withDestinationURL: desktop)

        let mover = TrashMover(homeDirectory: sandbox.home)
        #expect(TrashMover.isManagedContainer(container))
        #expect(TrashMover.isEmptiedContainer(container) == false)
        let outcome = mover.trashAsUser([container], reporter: .discard)

        #expect(outcome.failures.isEmpty && outcome.needsAdmin.isEmpty)
        #expect(outcome.trashed == [container])
        let fm = FileManager.default
        #expect(try fm.contentsOfDirectory(atPath: container.path) == [TrashMover.containerMetadataName])
        #expect(TrashMover.isEmptiedContainer(container) == true)
        #expect(fm.fileExists(atPath: trash.appending(path: "com.example.app/Data/Library/Preferences/com.example.app.plist").path))
        #expect(FileProbe.isSymbolicLink(trash.appending(path: "com.example.app/Data/Desktop").path))
        #expect(fm.fileExists(atPath: kept.path), "what the link points to is untouched")
    }

    @Test func aSecondRemovalGetsItsOwnFolderInTheTrash() throws {
        let sandbox = try Sandbox()
        let trash = try sandbox.folder(".Trash")
        _ = try sandbox.folder(".Trash/com.example.app")
        let container = try container(in: sandbox)
        let outcome = TrashMover(homeDirectory: sandbox.home).trashAsUser([container], reporter: .discard)
        #expect(outcome.failures.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: trash.path).sorted()
        #expect(names == ["com.example.app", "com.example.app 2"])
        #expect(FileManager.default.fileExists(atPath: trash.appending(path: "com.example.app 2/Data").path))
    }

    @Test func aFolderWithoutTheMetadataIsNoContainer() throws {
        let sandbox = try Sandbox()
        let item = try sandbox.file("Library/Caches/com.example.app/Cache.db")
        let folder = item.deletingLastPathComponent()
        #expect(!TrashMover.isManagedContainer(folder))
        #expect(TrashMover.isEmptiedContainer(folder) == false)
    }

    /// The scan no longer lists a container that only its shell is left of.
    @Test func anEmptiedContainerIsNoLeftover() async throws {
        let sandbox = try Sandbox()
        _ = try sandbox.folder(".Trash")
        let container = try container(in: sandbox)
        let scanner = LeftoverScanner(homeDirectory: sandbox.home, systemLibrary: sandbox.systemLibrary) { _ in false }
        let before = await scanner.scan(bundleIdentifier: "com.example.app", appName: "Example", declaredPaths: [])
        #expect(before.map(\.url.lastPathComponent).contains("com.example.app"))
        #expect(before.first { $0.url.lastPathComponent == "com.example.app" }?.kind == .containers)

        _ = TrashMover(homeDirectory: sandbox.home).trashAsUser([container], reporter: .discard)
        let after = await scanner.scan(bundleIdentifier: "com.example.app", appName: "Example", declaredPaths: [])
        #expect(!after.contains { $0.kind == .containers })
    }
}
