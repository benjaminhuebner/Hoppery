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

    @Test("Without the helper a permission repair waits for Repair…; with it, it runs")
    func administratorRepairWaitsOrRuns() async throws {
        let doctor = try #require(DoctorReport.decode(HousekeepingFixtures.doctor([HousekeepingFixtures.notWritable])))
        let waiting = AdministratorRecorder(helper: false, interactive: false)
        let agent = HomebrewBackend(executablePath: fakeTool, executor: FakeExecutor([:]), administrator: waiting.access)
        let left = await agent.act(on: doctor, request: HealthCheckRequest(trigger: .scheduled), context: context,
                                   path: fakeTool, reporter: .discard)
        #expect(waiting.ran.isEmpty)
        #expect(left.notices == [.repairNeedsPermission])

        let helper = AdministratorRecorder(helper: true, interactive: false)
        let withHelper = HomebrewBackend(executablePath: fakeTool, executor: FakeExecutor([:]), administrator: helper.access)
        let repaired = await withHelper.act(on: doctor, request: HealthCheckRequest(trigger: .scheduled), context: context,
                                            path: fakeTool, reporter: .discard)
        #expect(helper.ran.count == 1)
        #expect(repaired.notices.isEmpty)
        #expect(repaired.repaired == ["Gave me back Homebrew’s folders"])

        let cancelled = AdministratorRecorder(helper: false, interactive: true, failure: .userCancelled)
        let app = HomebrewBackend(executablePath: fakeTool, executor: FakeExecutor([:]), administrator: cancelled.access)
        let declined = await app.act(on: doctor, request: HealthCheckRequest(trigger: .requested, allowsAdministratorPrompt: true),
                                     context: context, path: fakeTool, reporter: .discard)
        #expect(cancelled.ran.count == 1)
        #expect(declined.notices == [.repairNeedsPermission])
        #expect(declined.failed.isEmpty)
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
}
