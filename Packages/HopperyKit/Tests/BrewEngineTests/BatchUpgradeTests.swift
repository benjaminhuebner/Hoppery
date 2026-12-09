//
//  BatchUpgradeTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Synchronization
import Testing

/// Several Homebrew updates in one `brew upgrade`: each package's own output, results from JSON, cancels.
@Suite("Batch upgrades")
struct BatchUpgradeTests {
    let fakeTool = "/usr/bin/true"

    /// `brew upgrade --cask firefox rectangle` in a terminal (reconstructed from brew 7's message strings): both
    /// downloads side by side in multi-line frames, then one install after the other, rectangle failing, the summary.
    static let twoCaskUpgradePTY =
        "\u{1B}[34m==>\u{1B}[0m \u{1B}[1mFetching downloads for: \u{1B}[32mfirefox\u{1B}[39m and \u{1B}[32mrectangle\u{1B}[39m\u{1B}[0m\r\n"
        // Frame 1: firefox's line is the inner one (ends with a newline), rectangle's ends the frame.
        + "\u{1B}[?2026h\u{1B}[34m⠋\u{1B}[0m Cask firefox (160.0) ###      Downloading  14.0MB/140.0MB\r\n"
        + "\u{1B}[K\u{1B}[34m⠋\u{1B}[0m Cask rectangle (2.0.4)      Downloading   1.0MB/  5.0MB\u{1B}[K\u{1B}[1F\u{1B}[?2026l"
        // Frame 2: rectangle is done and listed first, firefox goes on.
        + "\u{1B}[?2026h\u{1B}[32m✔︎\u{1B}[0m Cask rectangle (2.0.4)      Verified      5.0MB/  5.0MB\r\n"
        + "\u{1B}[K\u{1B}[34m⠙\u{1B}[0m Cask firefox (160.0) ######      Downloading  70.0MB/140.0MB\u{1B}[K\u{1B}[0G\u{1B}[?2026l"
        + "\u{1B}[?2026h\u{1B}[32m✔︎\u{1B}[0m Cask firefox (160.0)      Verified    140.0MB/140.0MB\r\n\u{1B}[K\u{1B}[?2026l"
        + "\u{1B}[32m==>\u{1B}[0m \u{1B}[1mUpgrading \u{1B}[32mfirefox\u{1B}[39m\u{1B}[0m\r\n"
        + "  159.0.1 -> 160.0\r\n"
        + "\u{1B}[34m==>\u{1B}[0m \u{1B}[1mBacking App 'Firefox.app' up to '/opt/homebrew/Caskroom/firefox/159.0.1/Firefox.app'\u{1B}[0m\r\n"
        + "\u{1B}[34m==>\u{1B}[0m \u{1B}[1mMoving App 'Firefox.app' to '/Applications/Firefox.app'\u{1B}[0m\r\n"
        + "\u{1B}[32m==>\u{1B}[0m \u{1B}[1mUpgrading \u{1B}[32mrectangle\u{1B}[39m\u{1B}[0m\r\n"
        + "  2.0.3 -> 2.0.4\r\n"
        + "\u{1B}[31mError:\u{1B}[0m rectangle: It seems there is already an App at '/Applications/Rectangle.app'.\r\n"
        + "\u{1B}[32m==>\u{1B}[0m \u{1B}[1mUpgraded 1 requested outdated package\u{1B}[0m\r\n"
        + "firefox 159.0.1 -> 160.0\r\n"

    private func items(_ tokens: [String], kind: PackageKind = .cask) -> ([UpgradeItem], [String: EventRecorder]) {
        var recorders: [String: EventRecorder] = [:]
        let items = tokens.map { token in
            let recorder = EventRecorder()
            recorders[token] = recorder
            return UpgradeItem(token: token, kind: kind, reporter: recorder.reporter)
        }
        return (items, recorders)
    }

    private static func outdatedJSON(casks: [String] = [], formulae: [String] = []) -> String {
        func entries(_ names: [String]) -> String {
            names.map { #"{"name": "\#($0)", "installed_versions": ["1.0"], "current_version": "2.0", "pinned": false}"# }
                .joined(separator: ", ")
        }
        return #"{"formulae": [\#(entries(formulae))], "casks": [\#(entries(casks))]}"#
    }

    private static let noCaveats = #"{"formulae": [], "casks": []}"#

    // MARK: Routing

    @Test("Each package gets its own downloads, sections and errors; lines of the whole run go to all")
    func routesOutputPerPackage() throws {
        let (items, recorders) = items(["firefox", "rectangle"])
        let router = UpgradeOutputRouter(items: items, stop: {})
        terminalLines(Self.twoCaskUpgradePTY).forEach(router.consume)
        router.finish()
        let firefox = try #require(recorders["firefox"]), rectangle = try #require(recorders["rectangle"])

        // The run's heading reaches both, and both show it as downloading.
        for recorder in [firefox, rectangle] {
            #expect(recorder.outputs.contains("==> Fetching downloads for: firefox and rectangle"))
            #expect(recorder.phases.contains("Downloading"))
        }
        #expect(firefox.outputs.contains("✔︎ Cask firefox (160.0)  Verified 140.0MB/140.0MB"))
        #expect(!firefox.outputs.contains { $0.contains("Cask rectangle") })
        #expect(rectangle.outputs.contains("✔︎ Cask rectangle (2.0.4)  Verified 5.0MB/5.0MB"))
        #expect(!rectangle.outputs.contains { $0.contains("Cask firefox") })

        // Byte progress per package. Firefox's first line was the frame's inner line; it still counts.
        #expect(firefox.progress.contains { abs($0 - 14.0 / 140 * 0.85) < 0.001 })
        #expect(firefox.progress.contains { abs($0 - 70.0 / 140 * 0.85) < 0.001 })
        #expect(rectangle.progress.contains { abs($0 - 1.0 / 5 * 0.85) < 0.001 })
        #expect(firefox.progress.isNonDecreasing && rectangle.progress.isNonDecreasing)

        // Sections: each package's install steps and errors stay with it.
        #expect(firefox.outputs.contains("==> Moving App 'Firefox.app' to '/Applications/Firefox.app'"))
        #expect(firefox.phases.contains("Moving to Applications"))
        #expect(!firefox.outputs.contains { $0.contains("rectangle:") })
        #expect(rectangle.outputs.contains("Error: rectangle: It seems there is already an App at '/Applications/Rectangle.app'."))
        #expect(!rectangle.outputs.contains { $0.contains("Moving App") })
        // Rectangle waited while firefox installed; firefox waits for the run to end once its section is over.
        #expect(rectangle.phases.contains("Waiting to install"))
        #expect(firefox.phases.contains("Finishing"))
        // The summary's version line names firefox.
        #expect(firefox.outputs.contains("firefox 159.0.1 -> 160.0"))
        #expect(!rectangle.outputs.contains("firefox 159.0.1 -> 160.0"))

        let result = router.result
        let lane = try #require(result.lane("rectangle"))
        let error = result.failure(of: lane, exitCode: 1, command: "brew upgrade --cask firefox rectangle")
        #expect(error.errorDescription?.contains("Keep Up to Date with Hoppery") == true)
        #expect(result.lane("firefox")?.parser.errorLines.isEmpty == true)
    }

    // MARK: Finishing early

    @Test("A package is reported done at its success line or when its section ends without an error")
    func reportsPackagesDoneDuringTheRun() {
        let reported = Mutex<[String]>([])
        func router(_ tokens: [String], kind: PackageKind = .cask) -> UpgradeOutputRouter {
            UpgradeOutputRouter(items: items(tokens, kind: kind).0, stop: {},
                                onUpgraded: { token in reported.withLock { $0.append(token) } })
        }
        func feed(_ router: UpgradeOutputRouter, _ lines: [String]) {
            lines.forEach { router.consume(ProcessLine(text: $0, stream: .stdout)) }
        }
        func take() -> [String] { reported.withLock { list in defer { list = [] }; return list } }

        // Casks: "🍺  <token> was successfully upgraded!".
        let casks = router(["a", "b"])
        feed(casks, ["==> Upgrading a", "==> Moving App 'A.app' to '/Applications/A.app'"])
        #expect(take().isEmpty)
        feed(casks, ["==> Purging files for version 1.0 of Cask a", "🍺  a was successfully upgraded!"])
        #expect(take() == ["a"])
        feed(casks, ["==> Upgrading b"])
        #expect(take().isEmpty, "a is reported once")

        // Formulae: "🍺  <Cellar>/<name>/<version>: …"; a dependency in the batch prints its own line inside the
        // other one's section.
        let formulae = router(["jq", "oniguruma", "wget"], kind: .formula)
        feed(formulae, ["==> Upgrading jq", "==> Upgrading jq dependency: oniguruma (6.9.9 -> 6.9.10)",
                        "==> Pouring oniguruma--6.9.10.arm64_tahoe.bottle.tar.gz",
                        "🍺  /opt/homebrew/Cellar/oniguruma/6.9.10: 25 files, 1.5MB"])
        #expect(take() == ["oniguruma"])
        feed(formulae, ["==> Pouring jq--1.8.1.arm64_tahoe.bottle.tar.gz", "/opt/homebrew/Cellar/jq/1.8.1: 19 files, 1.4MB"])
        #expect(take() == ["jq"])

        // Without a success line, the next section ends it; a package with an error line isn't reported.
        let sections = router(["firefox", "rectangle"])
        terminalLines(Self.twoCaskUpgradePTY).forEach(sections.consume)
        sections.finish()
        #expect(take() == ["firefox"])
        #expect(sections.result.lane("firefox")?.reportedUpgraded == true)
        #expect(sections.result.lane("rectangle")?.reportedUpgraded == false)
    }

    @Test("Section and run headings are told apart")
    func headings() {
        #expect(UpgradeOutputRouterProbe.sectionName("Upgrading firefox") == "firefox")
        #expect(UpgradeOutputRouterProbe.sectionName("Upgrading user/tap/tool") == "user/tap/tool")
        #expect(UpgradeOutputRouterProbe.sectionName("Upgrading 2 outdated packages:") == nil)
        #expect(UpgradeOutputRouterProbe.sectionName("Upgrading jq dependency: oniguruma (6.9.9 -> 6.9.10)") == nil)
        #expect(UpgradeOutputRouterProbe.isRunHeading("Upgraded 2 requested outdated packages"))
        #expect(UpgradeOutputRouterProbe.isRunHeading("Upgrading 1 dependent of upgraded formula:"))
        #expect(UpgradeOutputRouterProbe.isRunHeading("2 Pinned casks"))
        #expect(!UpgradeOutputRouterProbe.isRunHeading("Caveats"))
        #expect(UpgradeOutputRouterProbe.packageName(frameKey: "Bottle Manifest jq (1.8.1)") == "jq")
        #expect(UpgradeOutputRouterProbe.packageName(frameKey: "JSON API packages.arm64_tahoe.jws.json") == nil)
        #expect(UpgradeOutputRouterProbe.ownerName("Error: user/tap/tool: Download failed") == "user/tap/tool")
        #expect(UpgradeOutputRouterProbe.ownerName("Warning: Not upgrading firefox, the latest version is already installed") == "firefox")
        #expect(UpgradeOutputRouterProbe.ownerName("Error: The cask 'old-app' cannot be upgraded as-is. To fix this, run:") == "old-app")
        #expect(UpgradeOutputRouterProbe.ownerName("brew reinstall --cask --force old-app") == "old-app")
        #expect(UpgradeOutputRouterProbe.ownerName("  159.0.1 -> 160.0".trimmingCharacters(in: .whitespaces)) == nil)
    }

    // MARK: Results from JSON

    @Test("Which packages were upgraded comes from `brew outdated --json=v2`, not from the output")
    func resultsFromJSON() async throws {
        // The output claims both were upgraded and the exit status is 0; Homebrew's JSON still lists rectangle.
        let output = "==> Upgrading firefox\r\n🍺  firefox was successfully upgraded!\r\n"
            + "==> Upgrading rectangle\r\n🍺  rectangle was successfully upgraded!\r\n"
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask firefox rectangle": [.init(output: Self.noCaveats)],
            "upgrade --cask firefox rectangle": [.init(output: output)],
            "outdated --json=v2 --greedy-auto-updates --cask firefox rectangle":
                [.init(exitCode: 1, output: Self.outdatedJSON(casks: ["rectangle"]))],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let control = UpgradeControl()
        let reported = Mutex<[String]>([])
        control.setUpgradedHandler { token in reported.withLock { $0.append(token) } }
        let (items, recorders) = items(["firefox", "rectangle"])
        let outcomes = await brew.upgrade(items, control: control)

        #expect(reported.withLock { $0 } == ["firefox", "rectangle"])
        #expect(outcomes["firefox"]?.isSucceeded == true)
        guard case .failed(let error)? = outcomes["rectangle"] else {
            Issue.record("rectangle should have failed: \(String(describing: outcomes["rectangle"]))")
            return
        }
        // Its operation already finished as updated; the message says that it didn't.
        #expect(error.brewMessage == "Couldn’t finish updating it. Try again.")
        // One real command for both; each operation shows it.
        #expect(executor.argumentLines.filter { $0.hasPrefix("upgrade") } == ["upgrade --cask firefox rectangle"])
        #expect(recorders["firefox"]?.commands == ["true upgrade --cask firefox rectangle"])
        #expect(recorders["rectangle"]?.commands == ["true upgrade --cask firefox rectangle"])
        let upgrade = try #require(executor.commands.first { $0.arguments.first == "upgrade" })
        #expect(upgrade.usePTY)
    }

    @Test("A failed package gets its own friendly error; the others succeed")
    func failedPackageGetsItsOwnError() async throws {
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask firefox rectangle": [.init(output: Self.noCaveats)],
            "upgrade --cask firefox rectangle": [.init(exitCode: 1, output: Self.twoCaskUpgradePTY)],
            "outdated --json=v2 --greedy-auto-updates --cask firefox rectangle":
                [.init(exitCode: 1, output: Self.outdatedJSON(casks: ["rectangle"]))],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let (items, _) = items(["firefox", "rectangle"])
        let outcomes = await brew.upgrade(items, control: UpgradeControl())
        #expect(outcomes["firefox"]?.isSucceeded == true)
        guard case .failed(let error)? = outcomes["rectangle"] else {
            Issue.record("rectangle should have failed")
            return
        }
        #expect(error.brewMessage.contains("Keep Up to Date with Hoppery"))
    }

    @Test("Formulae run as their own `brew upgrade --formula`")
    func formulaeRunSeparately() async {
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask firefox": [.init(output: Self.noCaveats)],
            "upgrade --cask firefox": [.init(output: "==> Upgrading firefox\r\n")],
            "outdated --json=v2 --greedy-auto-updates --cask firefox": [.init(output: Self.outdatedJSON())],
            "upgrade --formula jq wget": [.init(output: "==> Upgrading jq\r\n==> Upgrading wget\r\n")],
            "outdated --json=v2 --formula jq wget": [.init(output: Self.outdatedJSON())],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let casks = items(["firefox"]).0, formulae = items(["jq", "wget"], kind: .formula).0
        let outcomes = await brew.upgrade(casks + formulae, control: UpgradeControl())
        #expect(outcomes.values.allSatisfy { $0.isSucceeded })
        #expect(outcomes.count == 3)
        #expect(executor.argumentLines.filter { $0.hasPrefix("upgrade") } == ["upgrade --cask firefox", "upgrade --formula jq wget"])
        // Caveats only matter for casks.
        #expect(!executor.argumentLines.contains { $0.hasPrefix("info") && $0.contains("jq") })
    }

    @Test("Option-like tokens never reach the command line")
    func rejectsOptionTokens() async {
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask firefox": [.init(output: Self.noCaveats)],
            "upgrade --cask firefox": [.init(output: "==> Upgrading firefox\r\n")],
            "outdated --json=v2 --greedy-auto-updates --cask firefox": [.init(output: Self.outdatedJSON())],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let outcomes = await brew.upgrade(items(["--force", "firefox"]).0, control: UpgradeControl())
        guard case .failed? = outcomes["--force"] else {
            Issue.record("--force should be refused")
            return
        }
        #expect(outcomes["firefox"]?.isSucceeded == true)
        #expect(!executor.argumentLines.contains { $0.contains("--force") })
    }

    // MARK: Cancelling

    @Test("A cancel while downloads run stops at once; the others come back to run again")
    func cancelDuringDownloads() {
        let stops = Mutex(0)
        let (items, recorders) = items(["a", "b", "c"])
        let router = UpgradeOutputRouter(items: items, stop: { stops.withLock { $0 += 1 } })
        ["==> Fetching downloads for: a, b and c",
         "⠋ Cask a (1.0)      Downloading   1.0MB/ 10.0MB",
         "⠋ Cask b (1.0)      Downloading   1.0MB/ 10.0MB"].forEach { router.consume(ProcessLine(text: $0, stream: .stdout)) }
        router.requestCancel("b")
        #expect(stops.withLock { $0 } == 1)
        #expect(recorders["b"]?.phases.last == "Cancelling")
        router.finish()

        let result = router.result
        #expect(result.stopped)
        #expect(result.lane("b")?.cancelHonored == true)
        for token in ["a", "c"] {
            let lane = result.lane(token)
            #expect(lane.map(result.wasInterrupted) == true, "\(token)")
        }
    }

    @Test("Once a package installs, a cancel waits for the next section; the installing one finishes")
    func cancelDuringInstalls() {
        let stops = Mutex(0)
        let (items, recorders) = items(["a", "b", "c"])
        let router = UpgradeOutputRouter(items: items, stop: { stops.withLock { $0 += 1 } })
        func feed(_ lines: [String]) { lines.forEach { router.consume(ProcessLine(text: $0, stream: .stdout)) } }
        feed(["==> Fetching downloads for: a, b and c",
              "✔︎ Cask a (1.0)      Verified  10.0MB/ 10.0MB",
              "✔︎ Cask b (1.0)      Verified  10.0MB/ 10.0MB",
              "✔︎ Cask c (1.0)      Verified  10.0MB/ 10.0MB",
              "==> Upgrading a", "==> Removing App '/Applications/A.app'"])

        router.requestCancel("a")  // past its point of no return
        #expect(recorders["a"]?.outputs.contains(StreamedCommand.finishingNotice) == true)
        router.requestCancel("c")
        feed(["==> Moving App 'A.app' to '/Applications/A.app'"])
        #expect(stops.withLock { $0 } == 0, "a is still being installed")
        feed(["==> Upgrading b"])
        #expect(stops.withLock { $0 } == 1)
        router.finish()

        let result = router.result
        #expect(result.lane("a")?.stage == .done)
        #expect(result.lane("a")?.cancelHonored == false)
        #expect(result.lane("b").map(result.wasInterrupted) == true)
        #expect(result.lane("b")?.parser.isCommitted == false, "b's heading isn't its install")
        #expect(result.lane("c")?.cancelHonored == true)
    }

    @Test("Cancelling one package stops the process; it ends cancelled, the others interrupted", .timeLimit(.minutes(1)))
    func cancelStopsTheProcess() async throws {
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask a b c": [.init(output: Self.noCaveats)],
            "upgrade --cask a b c": [.init(output: "==> Fetching downloads for: a, b and c\r\n⠋ Cask a (1.0)      Downloading   1.0MB/ 10.0MB\r\n",
                                           hold: .seconds(30))],
            "outdated --json=v2 --greedy-auto-updates --cask a b c": [.init(exitCode: 1, output: Self.outdatedJSON(casks: ["a", "b", "c"]))],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let control = UpgradeControl()
        let (items, _) = items(["a", "b", "c"])
        let run = Task { await brew.upgrade(items, control: control) }
        for await _ in executor.holding.stream { break }
        control.cancel("b")
        let outcomes = await run.value

        #expect(executor.sawCancel)
        guard case .cancelled? = outcomes["b"], case .interrupted? = outcomes["a"], case .interrupted? = outcomes["c"] else {
            Issue.record("unexpected outcomes: \(outcomes)")
            return
        }
    }

    @Test("A package cancelled before its run starts is dropped from the command")
    func cancelBeforeStart() async {
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask a b": [.init(output: Self.noCaveats)],
            "upgrade --cask a": [.init(output: "==> Upgrading a\r\n")],
            "outdated --json=v2 --greedy-auto-updates --cask a": [.init(output: Self.outdatedJSON())],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let control = UpgradeControl()
        control.cancel("b")
        let outcomes = await brew.upgrade(items(["a", "b"]).0, control: control)
        #expect(outcomes["a"]?.isSucceeded == true)
        guard case .cancelled? = outcomes["b"] else {
            Issue.record("b should be cancelled")
            return
        }
        #expect(executor.argumentLines.contains("upgrade --cask a"))
    }

    // MARK: Reinstalling instead

    @Test("A cask whose caveats say to reinstall is reinstalled after the others are upgraded")
    func reinstallFromCaveats() async throws {
        let info = #"""
        {"formulae": [], "casks": [{"token": "libreoffice-language-pack", "full_token": "libreoffice-language-pack",
          "tap": "homebrew/cask", "installed": "26.8.2", "artifacts": [],
          "caveats": "libreoffice-language-pack cannot be upgraded, instead use:\n\n  brew reinstall --cask libreoffice-language-pack\n"}]}
        """#
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask firefox libreoffice-language-pack": [.init(output: info)],
            "upgrade --cask firefox": [.init(output: "==> Upgrading firefox\r\n")],
            "outdated --json=v2 --greedy-auto-updates --cask firefox": [.init(output: Self.outdatedJSON())],
            "reinstall --cask libreoffice-language-pack": [.init(output: "==> Installing Cask libreoffice-language-pack\r\n")],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let (items, recorders) = items(["firefox", "libreoffice-language-pack"])
        let outcomes = await brew.upgrade(items, control: UpgradeControl())

        #expect(outcomes.values.allSatisfy { $0.isSucceeded })
        #expect(executor.argumentLines.filter { !$0.hasPrefix("info") && !$0.hasPrefix("outdated") }
                == ["upgrade --cask firefox", "reinstall --cask libreoffice-language-pack"])
        let pack = try #require(recorders["libreoffice-language-pack"])
        #expect(pack.outputs.contains { $0.contains("Hoppery installs it again") })
        #expect(pack.commands == ["true reinstall --cask libreoffice-language-pack"])
    }

    @Test("A cask Homebrew can't upgrade as-is is reinstalled the way Homebrew says")
    func reinstallAfterFailure() async throws {
        let output = "==> Fetching downloads for: old-app\r\n"
            + "Error: The cask 'old-app' cannot be upgraded as-is. To fix this, run:\r\n"
            + "brew reinstall --cask --force old-app\r\n"
        let executor = FakeExecutor(script: [
            "info --json=v2 --cask old-app": [.init(output: Self.noCaveats)],
            "upgrade --cask old-app": [.init(exitCode: 1, output: output)],
            "outdated --json=v2 --greedy-auto-updates --cask old-app": [.init(exitCode: 1, output: Self.outdatedJSON(casks: ["old-app"]))],
            "reinstall --cask --force old-app": [.init(output: "==> Installing Cask old-app\r\n")],
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: executor)
        let (items, recorders) = items(["old-app"])
        let outcomes = await brew.upgrade(items, control: UpgradeControl())
        #expect(outcomes["old-app"]?.isSucceeded == true)
        #expect(executor.argumentLines.last == "reinstall --cask --force old-app")
        #expect(recorders["old-app"]?.outputs.contains { $0.contains("couldn’t update old-app in place") } == true)
    }

    @Test("Only a `brew reinstall` command for this very cask counts")
    func reinstallSuggestion() {
        let caveats = ["libreoffice-language-pack cannot be upgraded, instead use:", "",
                       "  brew reinstall --cask libreoffice-language-pack"]
        #expect(HomebrewReinstall.suggestion(in: caveats, token: "libreoffice-language-pack")
                == ["reinstall", "--cask", "libreoffice-language-pack"])
        #expect(HomebrewReinstall.suggestion(in: caveats, token: "libreoffice") == nil)
        #expect(HomebrewReinstall.suggestion(in: ["brew reinstall --cask --force tap/x/old-app"], token: "old-app")
                == ["reinstall", "--cask", "--force", "old-app"])
        // Of Homebrew's options only --force is taken over.
        #expect(HomebrewReinstall.suggestion(in: ["brew reinstall --cask --zap --no-quarantine old-app"], token: "old-app")
                == ["reinstall", "--cask", "old-app"])
        #expect(HomebrewReinstall.suggestion(in: ["Use `brew upgrade --cask antigravity-cli` instead of `agy update`."],
                                             token: "antigravity-cli") == nil)
    }
}
