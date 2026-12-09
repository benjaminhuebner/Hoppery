//
//  DoctorTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Synchronization
import Testing

/// Records the administrator scripts it was asked to run, and says whether the helper runs them.
final class AdministratorRecorder: Sendable {
    private let scripts = Mutex<[String]>([])
    private let helper: Bool
    private let interactive: Bool
    private let failure: BrewError?

    init(helper: Bool, interactive: Bool = true, failure: BrewError? = nil) {
        self.helper = helper; self.interactive = interactive; self.failure = failure
    }

    var ran: [String] { scripts.withLock { $0 } }

    var access: AdministratorAccess {
        AdministratorAccess(
            run: { [self] script, _, _ in
                scripts.withLock { $0.append(script) }
                if let failure { throw failure }
            },
            runsWithoutPrompt: { [helper] in helper },
            isInteractive: { [interactive] in interactive }
        )
    }
}

/// `brew doctor --json` and what Hoppery does about its findings.
@Suite("Homebrew health")
struct DoctorTests {
    let fakeTool = "/usr/bin/true"
    let context = HomebrewDoctor.Context(prefix: "/opt/homebrew", home: "/Users/me", user: "me")

    private func remedy(_ text: String, commands: [String] = []) -> HomebrewDoctor.Remedy {
        HomebrewDoctor.remedy(for: DoctorReport.Finding(text: text, commands: commands), context: context)
    }

    // MARK: Decoding

    @Test("A real report decodes: four findings with their texts and commands")
    func decodesRealReport() throws {
        let report = try #require(DoctorReport.decode(HousekeepingFixtures.doctor))
        #expect(report.findings.count == 4)
        #expect(report.findings[0].headline == "Some installed casks are deprecated or disabled.")
        #expect(report.findings.allSatisfy { $0.commands.isEmpty })
    }

    @Test("Odd reports decode leniently or not at all")
    func lenientDecoding() {
        // An older Homebrew without --json prints an error, not a report.
        #expect(DoctorReport.decode("Error: invalid option: --json") == nil)
        #expect(DoctorReport.decode("{\"tier\": 1}") == nil)
        let unsupported = DoctorReport.decode(#"{"tier": "unsupported", "findings": [{"text": "A", "tier": "unsupported", "remediation": "Plain text"}, {"nope": 1}]}"#)
        #expect(unsupported?.findings == [DoctorReport.Finding(text: "A")])
        #expect(DoctorReport.decode(#"{"tier": 1, "findings": []}"#)?.findings.isEmpty == true)
    }

    // MARK: The allowlist

    @Test("A real report's findings are only logged: no trust, no certificate script, nothing for deprecated apps")
    func realFindingsAreLogged() async throws {
        let fake = FakeExecutor([:])
        let admin = AdministratorRecorder(helper: true)
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake, administrator: admin.access)
        let doctor = try #require(DoctorReport.decode(HousekeepingFixtures.doctor))
        let report = await brew.act(on: doctor, request: HealthCheckRequest(trigger: .scheduled), context: context,
                                    path: fakeTool, reporter: .discard)
        #expect(report.loggedFindings == 4)
        #expect(report.notices.isEmpty)
        #expect(report.repaired.isEmpty)
        #expect(fake.commands.isEmpty)
        #expect(admin.ran.isEmpty)
    }

    @Test("Broken links are removed with brew cleanup --prune-prefix, nothing broader")
    func brokenSymlinks() {
        #expect(remedy(HousekeepingFixtures.brokenSymlinks.text, commands: ["brew cleanup"])
                == .brew(["cleanup", "--prune-prefix"], summary: "Removed broken links in Homebrew’s folder"))
    }

    @Test("Missing dependencies are installed only for homebrew/core names")
    func missingDependencies() {
        guard case .brew(let arguments, _) = remedy(HousekeepingFixtures.missingDependencies.text,
                                                   commands: HousekeepingFixtures.missingDependencies.commands) else {
            Issue.record("expected a brew repair")
            return
        }
        #expect(arguments == ["install", "--as-dependency", "lame", "x264"])
        // A tap's package would be trusted on the way (`brew install` with the full name): never without the user.
        #expect(remedy(HousekeepingFixtures.missingDependencies.text,
                       commands: ["brew install --as-dependency user/tap/thing"]) == .log)
        #expect(remedy(HousekeepingFixtures.missingDependencies.text,
                       commands: ["brew install --as-dependency --force-bottle x"]) == .log)
    }

    @Test("Unlinked kegs aren't linked again: someone may have unlinked them on purpose")
    func unlinkedKegsStay() {
        #expect(remedy(HousekeepingFixtures.unlinkedKegs.text, commands: HousekeepingFixtures.unlinkedKegs.commands) == .log)
    }

    @Test("Deleting, git, untap and sudo remediations are never run")
    func destructiveRemediationsAreLogged() {
        #expect(remedy("You have multiple Cellars.\n", commands: ["rm -rf /opt/homebrew/Homebrew/Cellar"]) == .log)
        #expect(remedy("You have uncommitted modifications to Homebrew/brew.\n",
                       commands: ["git -C \"/opt/homebrew\" stash -u && git -C \"/opt/homebrew\" clean -d -f"]) == .log)
        #expect(remedy("You have an unnecessary local Core tap!\n", commands: ["brew untap homebrew/core"]) == .log)
        #expect(remedy("Your Xcode is configured with an invalid path.\n",
                       commands: ["sudo xcode-select --switch /Applications/Xcode.app"]) == .log)
        #expect(remedy("You have not agreed to the Xcode license.\n", commands: ["sudo xcodebuild -license"]) == .log)
    }

    @Test("Permissions are repaired by a script Hoppery writes, for Homebrew's own folders only")
    func permissionScript() {
        guard case .administrator(let fix) = remedy(HousekeepingFixtures.notWritable.text,
                                                    commands: HousekeepingFixtures.notWritable.commands) else {
            Issue.record("expected an administrator repair")
            return
        }
        #expect(fix.script == "/usr/sbin/chown -R me /opt/homebrew/share/man /opt/homebrew/share/zsh && /bin/chmod u+w /opt/homebrew/share/man /opt/homebrew/share/zsh")

        let missing = remedy("The following directories do not exist:\n  /opt/homebrew/var/homebrew/linked\n")
        guard case .administrator(let create) = missing else {
            Issue.record("expected an administrator repair")
            return
        }
        #expect(create.script == "/bin/mkdir -p /opt/homebrew/var/homebrew/linked && /usr/sbin/chown -R me /opt/homebrew/var/homebrew/linked")

        let caskroom = remedy("The staging path /opt/homebrew/Caskroom is not writable by the current user.\n")
        guard case .administrator(let staging) = caskroom else {
            Issue.record("expected an administrator repair")
            return
        }
        #expect(staging.script == "/usr/sbin/chown -R me /opt/homebrew/Caskroom")
        #expect(remedy("/private/tmp is world-writable but does not have the sticky bit set.\n")
                == .administrator(AdministratorFix(script: "/bin/chmod +t /private/tmp",
                                                   summary: "Protected the shared temporary folder (/private/tmp)")))
    }

    @Test("A path outside Homebrew's folders, or an odd one, stops the whole repair")
    func permissionPathsAreChecked() {
        let header = "The following directories are not writable by your user:\n"
        #expect(remedy(header + "  /etc\n") == .log)
        #expect(remedy(header + "  /opt/homebrew/share\n  /usr/local\n") == .log)
        #expect(remedy(header + "  /opt/homebrew/../../etc\n") == .log)
        #expect(remedy(header + "  relative/path\n") == .log)
        #expect(remedy(header + "  /Users/me\n") == .log)
        #expect(remedy("The staging path /Applications is not writable by the current user.\n") == .log)
        #expect(remedy("/var/tmp is world-writable but does not have the sticky bit set.\n") == .log)
        // Homebrew's cache in the home folder is Homebrew's.
        if case .administrator(let fix) = remedy(header + "  /Users/me/Library/Caches/Homebrew\n") {
            #expect(fix.script.contains("/Users/me/Library/Caches/Homebrew"))
        } else {
            Issue.record("Homebrew's cache should be repairable")
        }
        #expect(HomebrewDoctor.validUser("me; rm -rf /") == nil)
        #expect(HomebrewDoctor.validUser("-R") == nil)
    }

    @Test("What can't be repaired here and matters becomes a plain notice")
    func notices() {
        #expect(remedy("No developer tools installed.\n") == .notice(.developerToolsMissing))
        #expect(remedy("Your Command Line Tools are too outdated.\n") == .notice(.developerToolsOutdated))
        #expect(remedy("Your Xcode (15.0) at /Applications/Xcode.app is too outdated.\n") == .notice(.xcodeOutdated))
        #expect(remedy("You are using macOS 13.\nWe (and Apple) do not provide support for this old version.\n") == .notice(.macOSUnsupported))
        #expect(remedy("You are using macOS on Intel x86_64.\nWe do not provide support for this platform (as-of September 2026, announced August 2025).\n") == .notice(.intelUnsupported))
        // A pre-release macOS is the user's own choice: logged only.
        #expect(remedy("You are using macOS 28.\nWe do not provide support for this pre-release version.\n") == .log)
        // Only a newer release available: Software Update says so itself.
        #expect(remedy("A newer Command Line Tools release is available.") == .log)
    }

    // MARK: Who runs administrator repairs

    @Test("Administrator repairs run through the helper without a prompt, else only when the user asked in the app")
    func administratorRouting() {
        let scheduled = HealthCheckRequest(trigger: .scheduled)
        let asked = HealthCheckRequest(trigger: .requested, allowsAdministratorPrompt: true)
        #expect(AdministratorAccess.mayRun(scheduled, runsWithoutPrompt: true, isInteractive: false))   // agent, helper
        #expect(!AdministratorAccess.mayRun(scheduled, runsWithoutPrompt: false, isInteractive: false)) // agent, no helper
        #expect(!AdministratorAccess.mayRun(scheduled, runsWithoutPrompt: false, isInteractive: true))  // app, unasked
        #expect(AdministratorAccess.mayRun(asked, runsWithoutPrompt: false, isInteractive: true))       // app, Repair…
        #expect(!AdministratorAccess.mayRun(asked, runsWithoutPrompt: false, isInteractive: false))
    }

    @Test("Without the helper a permission repair waits for Repair…; with it, it runs")
    func administratorRepairWaitsOrRuns() async throws {
        let doctor = try #require(DoctorReport.decode(HousekeepingFixtures.doctor([HousekeepingFixtures.notWritable])))
        let executor = FakeExecutor([:])
        let waiting = AdministratorRecorder(helper: false, interactive: false)
        let agent = HomebrewBackend(executablePath: fakeTool, executor: executor, administrator: waiting.access)
        let left = await agent.act(on: doctor, request: HealthCheckRequest(trigger: .scheduled), context: context,
                                   path: fakeTool, reporter: .discard)
        #expect(waiting.ran.isEmpty)
        #expect(left.notices == [.repairNeedsPermission])

        let helper = AdministratorRecorder(helper: true, interactive: false)
        let withHelper = HomebrewBackend(executablePath: fakeTool, executor: executor, administrator: helper.access)
        let repaired = await withHelper.act(on: doctor, request: HealthCheckRequest(trigger: .scheduled), context: context,
                                            path: fakeTool, reporter: .discard)
        #expect(helper.ran == ["/usr/sbin/chown -R me /opt/homebrew/share/man /opt/homebrew/share/zsh && /bin/chmod u+w /opt/homebrew/share/man /opt/homebrew/share/zsh"])
        #expect(repaired.notices.isEmpty)
        #expect(repaired.repaired == ["Gave me back Homebrew’s folders"])

        let cancelled = AdministratorRecorder(helper: false, interactive: true, failure: .userCancelled)
        let app = HomebrewBackend(executablePath: fakeTool, executor: executor, administrator: cancelled.access)
        let declined = await app.act(on: doctor, request: HealthCheckRequest(trigger: .requested, allowsAdministratorPrompt: true),
                                     context: context, path: fakeTool, reporter: .discard)
        #expect(cancelled.ran.count == 1)
        #expect(declined.notices == [.repairNeedsPermission])
        #expect(declined.failed.isEmpty)
        #expect(executor.unscripted.isEmpty)
    }

    @Test("Safe mode's read-only check repairs nothing")
    func readOnlyCheck() async throws {
        let fake = FakeExecutor([:])
        let admin = AdministratorRecorder(helper: true)
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake, administrator: admin.access)
        let doctor = try #require(DoctorReport.decode(HousekeepingFixtures.doctor([HousekeepingFixtures.brokenSymlinks,
                                                                                  HousekeepingFixtures.notWritable])))
        let report = await brew.act(on: doctor, request: HealthCheckRequest(trigger: .scheduled, appliesFixes: false),
                                    context: context, path: fakeTool, reporter: .discard)
        #expect(report.isReadOnly)
        #expect(fake.commands.isEmpty)
        #expect(admin.ran.isEmpty)
    }

    @Test("The check runs brew doctor --json, takes its report despite exit 1, and runs the allowed repair as argv")
    func checkHealthEndToEnd() async {
        let fake = FakeExecutor([
            "--print-path": Self.developerToolsSelected,
            "doctor --json": .init(exitCode: 1, output: HousekeepingFixtures.doctor([HousekeepingFixtures.brokenSymlinks])),
            "cleanup --prune-prefix": .init(output: "Pruned 1 symbolic links from /opt/homebrew\n"),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake, administrator: AdministratorRecorder(helper: false).access)
        let report = await brew.checkHealth(HealthCheckRequest(trigger: .scheduled), reporter: .discard)
        #expect(fake.argumentLines == ["--print-path", "doctor --json", "cleanup --prune-prefix"])
        #expect(report?.repaired == ["Removed broken links in Homebrew’s folder"])

        let old = FakeExecutor(["--print-path": Self.developerToolsSelected,
                                "doctor --json": .init(exitCode: 1, stderr: "Error: invalid option: --json")])
        #expect(await HomebrewBackend(executablePath: fakeTool, executor: old).checkHealth(HealthCheckRequest(trigger: .scheduled), reporter: .discard) == nil)
        #expect(old.argumentLines == ["--print-path", "doctor --json"])
    }

    /// `xcode-select --print-path` naming a folder that exists.
    private static let developerToolsSelected = FakeExecutor.Reply(output: FileManager.default.temporaryDirectory.path + "\n")
    private static let noDeveloperTools = FakeExecutor.Reply(exitCode: 2, stderr: "xcode-select: error: unable to get active developer directory\n")

    /// Without Apple's command line tools, `brew doctor` would bring up macOS's install dialog, so it doesn't run.
    /// With the helper the tools are installed first; without it the check reports them missing.
    @Test("Without the command line tools doctor doesn't run; the helper installs them first")
    func missingDeveloperTools() async {
        let withoutHelper = FakeExecutor(["--print-path": Self.noDeveloperTools])
        let noHelper = AdministratorRecorder(helper: false)
        let report = await HomebrewBackend(executablePath: fakeTool, executor: withoutHelper, administrator: noHelper.access)
            .checkHealth(HealthCheckRequest(trigger: .scheduled), reporter: .discard)
        #expect(report?.notices == [.developerToolsMissing])
        #expect(withoutHelper.argumentLines == ["--print-path"], "doctor never runs")
        #expect(noHelper.ran.isEmpty)

        // Safe mode looks only.
        let helper = AdministratorRecorder(helper: true)
        let readOnly = await HomebrewBackend(executablePath: fakeTool, executor: FakeExecutor(["--print-path": Self.noDeveloperTools]),
                                             administrator: helper.access)
            .checkHealth(HealthCheckRequest(trigger: .scheduled, appliesFixes: false), reporter: .discard)
        #expect(readOnly?.notices == [.developerToolsMissing])
        #expect(helper.ran.isEmpty)

        // With the helper: Software Update installs them as root, then doctor runs. (The fake's tools never appear,
        // so the install counts as failed and the notice stays; what matters is what ran.)
        let installs = FakeExecutor(["--print-path": Self.noDeveloperTools])
        let root = AdministratorRecorder(helper: true)
        let installed = await HomebrewBackend(executablePath: fakeTool, executor: installs, administrator: root.access)
            .checkHealth(HealthCheckRequest(trigger: .scheduled), reporter: .discard)
        #expect(root.ran == [DeveloperTools.rootInstallScript])
        #expect(installed?.notices == [.developerToolsMissing])
        #expect(!installs.argumentLines.contains("doctor --json"))
    }

    @Test("Once Software Update installed the tools, the check goes on with doctor")
    func developerToolsInstalledThenDoctor() async {
        let tools = Mutex(false)
        let base = FakeExecutor(["doctor --json": .init(output: HousekeepingFixtures.doctor([]))])
        let executor = ToolsAppearExecutor(base: base, installed: { tools.withLock { $0 } },
                                           selected: Self.developerToolsSelected, missing: Self.noDeveloperTools)
        let root = AdministratorAccess(run: { _, _, _ in tools.withLock { $0 = true } },
                                       runsWithoutPrompt: { true }, isInteractive: { false })
        let report = await HomebrewBackend(executablePath: fakeTool, executor: executor, administrator: root)
            .checkHealth(HealthCheckRequest(trigger: .scheduled), reporter: .discard)
        #expect(report?.notices == [])
        #expect(base.argumentLines == ["doctor --json"])
    }

    // MARK: After a failure

    @Test("Only failures Hoppery doesn't explain, or permission problems, ask doctor")
    func whichFailuresAskDoctor() {
        func asks(_ errors: [String]) -> Bool {
            BrewOutputParser.needsHealthCheck(errorLines: errors, otherLines: [], tool: .homebrew)
        }
        #expect(asks(["Something nobody has seen before went wrong."]))
        #expect(asks(["Permission denied @ apply2files - /opt/homebrew/share/man/man1"]))
        #expect(!asks(["Download failed on Cask 'firefox' with message: curl: (6) Could not resolve host"]))
        #expect(!asks(["Refusing to load cask user/tap/thing from untrusted tap user/tap."]))
        #expect(!asks(["It seems there is already an App at '/Applications/Firefox.app'."]))
        #expect(!asks(["You have not agreed to the Xcode license. Please resolve this by running:"]))
    }

    @Test("An unexplained failure asks doctor once, repairs, and runs the command again")
    func repairAndRetry() async throws {
        let executor = FakeExecutor(script: [
            "upgrade --cask firefox": [
                .init(exitCode: 1, output: "Error: Something nobody has seen before went wrong.\r\n"),
                .init(output: Fixtures.brewUpgradeLines.joined(separator: "\r\n") + "\r\n"),
            ],
            "--print-path": [Self.developerToolsSelected],
            "doctor --json": [.init(exitCode: 1, output: HousekeepingFixtures.doctor([HousekeepingFixtures.brokenSymlinks]))],
            "cleanup --prune-prefix": [.init(output: "Pruned 1 symbolic links from /opt/homebrew\n")],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: PauseRecorder().lockWait)
        let recorder = EventRecorder()
        try await brew.upgrade(token: "firefox", kind: .cask, reporter: recorder.reporter)
        #expect(executor.argumentLines == ["upgrade --cask firefox", "--print-path", "doctor --json", "cleanup --prune-prefix",
                                           "upgrade --cask firefox"])
        #expect(recorder.outputs.contains("Hoppery repaired Homebrew and tries again."))
        let report = brew.takeHealthReport()
        #expect(report?.repaired.count == 1)
        #expect(brew.takeHealthReport() == nil)
    }

    @Test("Doctor isn't asked again for a failure right after the last check, and nothing repaired means no retry")
    func noRepeatedChecks() async {
        let executor = FakeExecutor(script: [
            "upgrade --cask firefox": [.init(exitCode: 1, output: "Error: Something nobody has seen before went wrong.\r\n")],
            "--print-path": [Self.developerToolsSelected],
            "doctor --json": [.init(exitCode: 1, output: HousekeepingFixtures.doctor)],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor, lockWait: PauseRecorder().lockWait)
        await #expect(throws: BrewError.self) { try await brew.upgrade(token: "firefox", kind: .cask, reporter: .discard) }
        await #expect(throws: BrewError.self) { try await brew.upgrade(token: "firefox", kind: .cask, reporter: .discard) }
        #expect(executor.argumentLines == ["upgrade --cask firefox", "--print-path", "doctor --json", "upgrade --cask firefox"])
    }
}

/// Answers `xcode-select --print-path` by whether the tools are installed yet; everything else goes to `base`.
private final class ToolsAppearExecutor: CommandExecuting {
    let base: FakeExecutor
    let installed: @Sendable () -> Bool
    let selected: FakeExecutor.Reply
    let missing: FakeExecutor.Reply

    init(base: FakeExecutor, installed: @escaping @Sendable () -> Bool, selected: FakeExecutor.Reply,
         missing: FakeExecutor.Reply) {
        self.base = base; self.installed = installed; self.selected = selected; self.missing = missing
    }

    func run(_ command: ShellCommand, timeout: Duration?) async throws -> ProcessResult {
        guard command.arguments == ["--print-path"] else { return try await base.run(command, timeout: timeout) }
        let reply = installed() ? selected : missing
        return ProcessResult(exitCode: reply.exitCode, stdout: reply.output, stderr: reply.stderr)
    }

    func stream(_ command: ShellCommand, onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> ProcessResult {
        try await base.stream(command, onLine: onLine)
    }
}
