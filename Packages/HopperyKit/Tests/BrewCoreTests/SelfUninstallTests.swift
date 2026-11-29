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
@Suite("Uninstall Hoppery: order and failures")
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

@Suite("Uninstall Hoppery: what is removed")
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
        await #expect(throws: BrewError.self) { try await uninstaller.perform(.touchID) }
    }

    @Test func thePreferencesGoOnceMoreAfterTheApp() async throws {
        let calls = LineCollector()
        let uninstaller = LiveSelfUninstaller(
            system: FakeSystem(), files: FakeHome().files,
            removePreferences: { calls.append("preferences \($0)") },
            moveAppToTrash: { calls.append("app") }
        )
        try await uninstaller.perform(.application)
        // What was written while the steps ran doesn't stay behind.
        #expect(calls.lines == ["app", "preferences com.benjaminhuebner.Hoppery"])
    }
}
