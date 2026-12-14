//
//  SelfUninstallTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.11.26.
//

@testable import BrewCore
import Darwin
import Foundation
import Synchronization
import Testing

/// Records the steps it performs, and fails at one of them until told otherwise.
private final class FakeUninstaller: SelfUninstalling {
    private struct State {
        var performed: [SelfUninstallStep] = []
        var failing: SelfUninstallStep?
    }

    private let state: Mutex<State>
    private let steps: [SelfUninstallStep]

    init(steps: [SelfUninstallStep] = SelfUninstallStep.allCases, failing: SelfUninstallStep? = nil) {
        self.steps = steps
        self.state = Mutex(State(failing: failing))
    }

    var performed: [SelfUninstallStep] { state.withLock { $0.performed } }
    func stopFailing() { state.withLock { $0.failing = nil } }

    func plan() async -> [SelfUninstallStep] { steps }

    func perform(_ step: SelfUninstallStep) async throws {
        let fails = state.withLock { s in
            s.performed.append(step)
            return s.failing == step
        }
        if fails { throw BrewError.commandFailed(command: "Hoppery helper", exitCode: 1, message: "The helper didn’t answer.") }
    }
}

/// Background items with fixed states; records what is unregistered.
private struct FakeSystem: SystemIntegrating {
    var statuses: [BackgroundItem: BackgroundItemStatus] = [:]
    var uninstaller: any SelfUninstalling = UnavailableSelfUninstaller()
    let unregistered = LineCollector()

    func status(of item: BackgroundItem) -> BackgroundItemStatus { statuses[item] ?? .notRegistered }
    func register(_ item: BackgroundItem) throws {}
    func unregister(_ item: BackgroundItem) async throws { unregistered.append(item.rawValue) }
    func openLoginItemsSettings() {}
    var selfUninstaller: any SelfUninstalling { uninstaller }
}

@MainActor
@Suite("Uninstall Hoppery: order and failures", .timeLimit(.minutes(1)))
struct SelfUninstallRunTests {
    /// The preview model's state, after startup (the scheduler running), with `uninstaller` behind its system.
    private func model(_ uninstaller: FakeUninstaller) -> HopperyModel {
        let model = HopperyModel.previewReplacing(system: FakeSystem(uninstaller: uninstaller))
        model.hasFinishedStartup = true
        model.startBackgroundLoop()
        return model
    }

    @Test func runsEveryStepInOrderAndFinishes() async {
        let uninstaller = FakeUninstaller()
        let model = model(uninstaller)
        await model.uninstallHoppery()

        #expect(uninstaller.performed == [.updater, .savedPassword, .touchID, .helper, .userFiles, .application])
        #expect(model.selfUninstall.phase == .finished)
        #expect(SelfUninstallStep.allCases.allSatisfy { model.selfUninstall.state(of: $0) == .done })
        // Nothing starts on its own any more: the app quits next.
        #expect(model.backgroundTask == nil)
        #expect(!model.hasFinishedStartup)
    }

    @Test func runsOnlyThePlannedSteps() async {
        // No Touch ID line of Hoppery's, the updater and the helper never registered.
        let uninstaller = FakeUninstaller(steps: [.userFiles, .application])
        let model = model(uninstaller)
        await model.prepareSelfUninstall()
        #expect(model.selfUninstall.steps == [.userFiles, .application])
        await model.uninstallHoppery()
        #expect(uninstaller.performed == [.userFiles, .application])
    }

    @Test func aFailedStepStopsTheRestAndTryAgainGoesOnFromIt() async {
        let uninstaller = FakeUninstaller(failing: .touchID)
        let model = model(uninstaller)
        await model.uninstallHoppery()

        let state = model.selfUninstall
        #expect(uninstaller.performed == [.updater, .savedPassword, .touchID])
        #expect(state.phase == .failed(.touchID))
        #expect(state.state(of: .savedPassword) == .done)
        #expect(state.state(of: .touchID) == .failed("The helper didn’t answer."))
        #expect([SelfUninstallStep.helper, .userFiles, .application].allSatisfy { state.state(of: $0) == .waiting })
        // Hoppery keeps working meanwhile.
        #expect(model.hasFinishedStartup)
        #expect(model.backgroundTask != nil)

        uninstaller.stopFailing()
        await model.uninstallHoppery()
        #expect(uninstaller.performed == [.updater, .savedPassword, .touchID, .touchID, .helper, .userFiles, .application])
        #expect(state.phase == .finished)
    }

    @Test func cancelAfterAFailureStartsOverNextTime() async {
        let uninstaller = FakeUninstaller(failing: .helper)
        let model = model(uninstaller)
        model.requestSelfUninstall()
        await model.uninstallHoppery()
        model.dismissSelfUninstall()

        #expect(!model.selfUninstall.isRequested)
        #expect(model.selfUninstall.phase == .ready)
        #expect(model.selfUninstall.steps.isEmpty)
        #expect(model.selfUninstall.state(of: .updater) == .waiting)
    }

    @Test func refusesWhileAppsAreWorkedOn() async throws {
        let uninstaller = FakeUninstaller()
        let model = model(uninstaller)
        let op = try #require(model.install(.cask("raycast")))
        #expect(model.selfUninstallWaitReason != nil)

        await model.uninstallHoppery()
        #expect(uninstaller.performed.isEmpty)
        #expect(model.selfUninstall.phase == .ready)
        #expect(model.selfUninstall.refusal != nil)

        await model.wait(for: [op])
        #expect(model.selfUninstallWaitReason == nil)
        await model.uninstallHoppery()
        #expect(model.selfUninstall.phase == .finished)
        #expect(model.selfUninstall.refusal == nil)
    }

    @Test func refusesBeforeStartupFinished() async {
        let uninstaller = FakeUninstaller()
        let model = model(uninstaller)
        // Startup ends by registering the background items again.
        model.hasFinishedStartup = false
        await model.uninstallHoppery()
        #expect(uninstaller.performed.isEmpty)
        #expect(model.selfUninstall.refusal != nil)
    }

    @Test func refusesWhileHopperyAgentRunsAPass() async {
        let lockURL = FileManager.default.temporaryDirectory.appending(path: "maintenance-\(UUID().uuidString).lock")
        defer { try? FileManager.default.removeItem(at: lockURL) }
        // The agent's lock: another open file with its own `flock`, as in another process.
        let descriptor = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        #expect(flock(descriptor, LOCK_EX | LOCK_NB) == 0)

        let uninstaller = FakeUninstaller()
        let model = model(uninstaller)
        await model.uninstallHoppery(lockURL: lockURL)
        #expect(uninstaller.performed.isEmpty)
        #expect(model.selfUninstall.refusal == "Hoppery is updating apps in the background. Try again in a few minutes.")

        close(descriptor)
        await model.uninstallHoppery(lockURL: lockURL)
        // The tests beside this one start programs. One forked just before the `close` holds the open file, and
        // with it the lock, until it has started.
        for _ in 0..<100 where model.selfUninstall.refusal?.contains("in the background") == true {
            try? await Task.sleep(for: .milliseconds(20))
            await model.uninstallHoppery(lockURL: lockURL)
        }
        #expect(model.selfUninstall.phase == .finished)
    }
}

/// A home folder of its own, with every file Uninstall Hoppery removes and some it must leave.
private struct FakeHome {
    let root = FileManager.default.temporaryDirectory.appending(path: "hoppery-home-\(UUID().uuidString)")
    var home: URL { root.appending(path: "home") }
    var trash: URL { home.appending(path: ".Trash") }
    var files: HopperyFiles {
        // The keychain is a file that doesn't exist: nothing here looks at, or removes from, the Mac's own.
        HopperyFiles(home: home, passwordKeychain: root.appending(path: "Library/Keychains/System.keychain"))
    }

    func url(_ path: String) -> URL { home.appending(path: path) }

    func makeFolder(_ path: String) throws {
        try FileManager.default.createDirectory(at: url(path), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url(path).appending(path: "content"))
    }

    func makeFile(_ path: String) throws {
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url(path))
    }

    func exists(_ path: String) -> Bool { LiveSelfUninstaller.exists(url(path)) }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Uninstall Hoppery: what is removed", .timeLimit(.minutes(1)))
struct SelfUninstallRemovalTests {
    @Test func filesAreExactPaths() {
        let files = HopperyFiles(home: URL(fileURLWithPath: "/Users/someone"))
        #expect(files.movedToTrash.map(\.path) == ["/Users/someone/Library/Application Support/Hoppery"])
        #expect(files.deleted.map(\.path) == [
            "/Users/someone/Library/Caches/com.benjaminhuebner.Hoppery",
            "/Users/someone/Library/Caches/com.benjaminhuebner.Hoppery.agent",
            "/Users/someone/Library/HTTPStorages/com.benjaminhuebner.Hoppery",
            "/Users/someone/Library/HTTPStorages/com.benjaminhuebner.Hoppery.binarycookies",
            "/Users/someone/Library/HTTPStorages/com.benjaminhuebner.Hoppery.agent",
            "/Users/someone/Library/HTTPStorages/com.benjaminhuebner.Hoppery.agent.binarycookies",
            "/Users/someone/Library/Saved Application State/com.benjaminhuebner.Hoppery.savedState",
            "/Users/someone/Library/Preferences/com.benjaminhuebner.Hoppery.plist",
        ])
        #expect(HopperyFiles.preferencesDomain == "com.benjaminhuebner.Hoppery")
        #expect(files.passwordKeychain.path == "/Library/Keychains/System.keychain")
        #expect(files.removePasswordScript
            == "while /usr/bin/security delete-generic-password -s com.benjaminhuebner.Hoppery.helper "
            + "/Library/Keychains/System.keychain >/dev/null 2>&1; do :; done")
    }

    @Test func aPasswordLeftInTheKeychainGoesWithTheRootScript() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        // No helper answers (it was never allowed, or it is gone), but its item is still in the keychain.
        let inKeychain = Mutex(true)
        let scripts = LineCollector()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: fake.files,
            runAsAdministrator: { script, _ in
                scripts.append(script)
                inKeychain.withLock { $0 = false }
            },
            keychainHasPassword: { _ in inKeychain.withLock { $0 } }
        )
        #expect(await uninstaller.plan().contains(.savedPassword))
        try await uninstaller.perform(.savedPassword)
        #expect(scripts.lines == [fake.files.removePasswordScript])
        #expect(await !uninstaller.plan().contains(.savedPassword))

        // A helper that says it removed everything but left the item: the script runs after it; an item that stays
        // fails the step.
        let stubborn = LiveSelfUninstaller(
            system: FakeSystem(statuses: [.helper: .enabled]), files: fake.files,
            askHelper: { _ in PrivilegedHelper.Reply() },
            runAsAdministrator: { _, _ in },
            keychainHasPassword: { _ in true }
        )
        await #expect(throws: BrewError.unsupported("Couldn’t remove the saved password.")) {
            try await stubborn.perform(.savedPassword)
        }
    }

    @Test func userFilesGoAndNothingElse() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        try fake.makeFile("Library/Application Support/Hoppery/taps.json")
        try fake.makeFile("Library/Application Support/Hoppery/sources.json")
        try fake.makeFolder("Library/Caches/com.benjaminhuebner.Hoppery/Catalog")
        try fake.makeFolder("Library/HTTPStorages/com.benjaminhuebner.Hoppery")
        try fake.makeFile("Library/HTTPStorages/com.benjaminhuebner.Hoppery.binarycookies")
        try fake.makeFolder("Library/HTTPStorages/com.benjaminhuebner.Hoppery.agent")
        try fake.makeFolder("Library/Saved Application State/com.benjaminhuebner.Hoppery.savedState")
        try fake.makeFile("Library/Preferences/com.benjaminhuebner.Hoppery.plist")
        // A link in Hoppery's place goes as a link; what it points at stays.
        try fake.makeFolder("Elsewhere/Kept")
        try FileManager.default.createSymbolicLink(at: fake.url("Library/Caches/com.benjaminhuebner.Hoppery.agent"),
                                                   withDestinationURL: fake.url("Elsewhere/Kept"))
        // Names that only start like Hoppery's, and other apps' files.
        let others = [
            "Library/Application Support/Hoppery Backup",
            "Library/Caches/com.benjaminhuebner.HopperyBeta",
            "Library/Caches/Homebrew",
            "Library/Preferences/com.benjaminhuebner.HopperyBeta.plist",
            "Library/Logs/Homebrew",
        ]
        for path in others { try fake.makeFolder(path) }

        let trashed = LineCollector()
        let domains = LineCollector()
        let trash = fake.trash
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: fake.files,
            moveToTrash: { url in
                trashed.append(url.path)
                try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: url, to: trash.appending(path: url.lastPathComponent))
            },
            removePreferences: { domains.append($0) }
        )
        try await uninstaller.perform(.userFiles)

        #expect(trashed.lines == [fake.url("Library/Application Support/Hoppery").path])
        #expect(fake.exists(".Trash/Hoppery/sources.json"))
        #expect(domains.lines == ["com.benjaminhuebner.Hoppery"])
        for url in fake.files.deleted { #expect(!LiveSelfUninstaller.exists(url), "\(url.path)") }
        #expect(fake.exists("Elsewhere/Kept/content"))
        for path in others { #expect(fake.exists(path), "\(path)") }

        // Again, with everything gone already: nothing to do, no failure.
        try await uninstaller.perform(.userFiles)
        #expect(trashed.lines.count == 1)
    }

    @Test("The last step deletes the preferences file after cfprefsd wrote the emptied domain into it")
    func theLastStepWaitsForTheEmptiedDomain() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        let file = fake.files.preferencesFile
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: fake.files,
            removePreferences: { _ in
                // The key that makes the domain change is written at once, the emptied domain later.
                _ = (["Hoppery.isUninstalling": true] as NSDictionary).write(to: file, atomically: true)
                Task.detached {
                    try? await Task.sleep(for: .milliseconds(600))
                    _ = NSDictionary().write(to: file, atomically: true)
                }
            },
            moveAppToTrash: {},
            preferencesWriteTimeout: .seconds(10)
        )
        let started = ContinuousClock.now
        try await uninstaller.perform(.application)
        #expect(!LiveSelfUninstaller.exists(file))
        #expect(ContinuousClock.now - started >= .milliseconds(600))
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func withoutAWriteThePreferencesFileGoesAfterTheTimeout() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        try fake.makeFile("Library/Preferences/com.benjaminhuebner.Hoppery.plist")
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: fake.files,
            removePreferences: { _ in }, moveAppToTrash: {},
            preferencesWriteTimeout: .milliseconds(300)
        )
        try await uninstaller.perform(.application)
        #expect(!LiveSelfUninstaller.exists(fake.files.preferencesFile))
    }

    @Test func savedPasswordsGoThroughTheHelper() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        let requests = Mutex<[PrivilegedHelper.Request]>([])
        let scripts = LineCollector()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(statuses: [.helper: .enabled]), files: fake.files,
            askHelper: { request in
                requests.withLock { $0.append(request) }
                return PrivilegedHelper.Reply(hasPassword: false)
            },
            runAsAdministrator: { script, _ in scripts.append(script) }
        )
        try await uninstaller.perform(.savedPassword)
        #expect(requests.withLock { $0 } == [.forgetAllPasswords])
        #expect(scripts.lines.isEmpty)
    }

    @Test func aHelperThatFailsFallsBackToTheRootScript() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        let inKeychain = Mutex(true)
        let scripts = LineCollector()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(statuses: [.helper: .enabled]), files: fake.files,
            askHelper: { _ in
                throw BrewError.commandFailed(command: "Hoppery helper", exitCode: 1,
                                              message: "Couldn’t remove the saved passwords.")
            },
            runAsAdministrator: { script, _ in
                scripts.append(script)
                inKeychain.withLock { $0 = false }
            },
            keychainHasPassword: { _ in inKeychain.withLock { $0 } }
        )
        try await uninstaller.perform(.savedPassword)
        #expect(scripts.lines == [fake.files.removePasswordScript])
    }

    @Test func noHelperAndNoPasswordMeansNothingToAsk() async throws {
        let fake = FakeHome()
        defer { fake.remove() }
        let asked = CallCounter()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: fake.files,
            askHelper: { _ in asked.increment(); return PrivilegedHelper.Reply() },
            runAsAdministrator: { _, _ in asked.increment() }
        )
        try await uninstaller.perform(.savedPassword)
        try await uninstaller.perform(.helper)
        try await uninstaller.perform(.updater)
        #expect(asked.count == 0)
        #expect(await uninstaller.plan() == [.userFiles, .application])
    }

    @Test func touchIDLineGoesOnlyWhenHopperyAddedIt() async throws {
        let added = Mutex(true)
        let scripts = LineCollector()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(statuses: [.updater: .enabled, .helper: .enabled]), files: FakeHome().files,
            runAsAdministrator: { script, _ in
                scripts.append(script)
                added.withLock { $0 = false }
            },
            hopperyAddedTouchID: { added.withLock { $0 } }
        )
        #expect(await uninstaller.plan() == SelfUninstallStep.allCases)
        try await uninstaller.perform(.touchID)
        #expect(scripts.lines == [TouchIDSudo.disableScript])

        // Gone (or the user's own line, which isn't Hoppery's): nothing to do, and it isn't listed.
        try await uninstaller.perform(.touchID)
        #expect(scripts.lines.count == 1)
        #expect(await !uninstaller.plan().contains(.touchID))
    }

    @Test func aTouchIDLineThatStaysFailsTheStep() async {
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: FakeHome().files,
            runAsAdministrator: { _, _ in },
            hopperyAddedTouchID: { true }
        )
        await #expect(throws: BrewError.unsupported("Couldn’t remove the Touch ID setting Hoppery added.")) {
            try await uninstaller.perform(.touchID)
        }
    }

    @Test func backgroundItemsAreUnregisteredOnlyWhenRegistered() async throws {
        let system = FakeSystem(statuses: [.updater: .requiresApproval, .helper: .notRegistered])
        let uninstaller = LiveSelfUninstaller(system: system, files: FakeHome().files)
        try await uninstaller.perform(.updater)
        try await uninstaller.perform(.helper)
        #expect(system.unregistered.lines == ["updater"])
    }

    @Test func thePreferencesGoOnceMoreAfterTheApp() async throws {
        let calls = LineCollector()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: FakeHome().files,
            removePreferences: { calls.append("preferences \($0)") },
            moveAppToTrash: { calls.append("app") },
            preferencesWriteTimeout: .zero
        )
        try await uninstaller.perform(.application)
        // What was written while the steps ran doesn't stay behind.
        #expect(calls.lines == ["app", "preferences com.benjaminhuebner.Hoppery"])
    }
}
