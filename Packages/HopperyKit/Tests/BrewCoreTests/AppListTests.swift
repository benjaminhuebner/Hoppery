//
//  AppListTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Testing
@testable import BrewCore

/// The preview catalog plus what the model's taps add, merged the way the real catalog merges them: the casks
/// `tapCasks` names for each tap on this Mac.
struct ListCatalog: CatalogService {
    var tapCasks: [String: [String]] = [:]
    let base = PreviewCatalogService()

    func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot {
        var snapshot = SampleData.snapshot
        for tap in input.tapCatalog.taps {
            for token in tapCasks[tap.name] ?? [] {
                snapshot.apps[.cask(token)] = CatalogApp(
                    id: .cask(token), kind: .cask, name: TapName.shortName(token), version: "1.0",
                    offers: [SourceOffer(sourceID: .homebrew, sourceKind: .homebrew, sourceName: "Homebrew (\(tap.name))",
                                         token: token, kind: .cask, version: "1.0")])
            }
        }
        return snapshot
    }
    func enrichment(for app: CatalogApp) async -> AppEnrichment { .empty }
    func clearCache() async {}
}

// MARK: - Reading and writing the file

@Suite struct AppListFormatTests {
    @Test func readsLenientlyAndKeepsOnlyWhatHopperyCanUse() throws {
        let text = "\u{FEFF}# A Brewfile from somewhere\r\n"
            + """
            tap "Acme/homebrew-Tools", "https://git.acme.dev/brew/tools.git", trusted: true
            tap "homebrew/bundle"
            tap "-x/evil"
            cask_args appdir: "~/Applications"

            brew "openssl@3"
            brew "python@3.13", link: true
            brew 'wget'
            brew("jq")
            brew "acme/homebrew-tools/tart", args: ["HEAD"]
              cask "firefox", args: { appdir: "~/Applications" }
            cask "homebrew/cask/visual-studio-code"
            cask "homebrew/cask-fonts/font-fira-code"
            cask "Firefox"
            cask "ok" # what it is
            mas "Xcode", id: 497799835
            vscode "ms-python.python"
            whalebrew "whalebrew/wget"
            cask "../../etc/passwd"
            cask "a/b"
            brew "-rf"
            brew "evil; rm -rf ~"
            brewfile "jq"
            # hoppery-app "com.example.Lumen", name: "Lumen", source: "https://example.com/hoppery.json"
            """

        let list = AppList(parsing: text)

        #expect(list.taps == [AppList.Tap(name: "acme/tools", remote: "https://git.acme.dev/brew/tools.git", isTrusted: true)])
        #expect(list.entries == [
            .formula("openssl@3"), .formula("python@3.13"), .formula("wget"), .formula("jq"),
            .formula("acme/tools/tart"),
            .cask("firefox"), .cask("visual-studio-code"), .cask("font-fira-code"), .cask("ok"),
        ], "the developer-app comment lines of earlier versions are comments like any other")
    }

    @Test func aRemoteThatIsntAGitAddressIsDropped() {
        let list = AppList(parsing: #"tap "acme/tools", "--upload-pack=touch /tmp/x""#)
        #expect(list.taps == [AppList.Tap(name: "acme/tools")])
    }

    @Test func emptyAndForeignFilesListNothing() {
        #expect(AppList(parsing: "").entries.isEmpty)
        #expect(AppList(parsing: "{\"apps\": [\"firefox\"]}\n<html>cask</html>").entries.isEmpty)
    }

    @Test func writingQuotesSoRubyAndTheReaderAgree() throws {
        let text = AppList(taps: [AppList.Tap(name: "acme/tools", remote: "https://git.acme.dev/#{x}.git")],
                           entries: [.cask("firefox")]).text(header: ["Two\nlines"])

        // `#{…}` would be interpolated by Ruby inside double quotes; escaped, it stays text.
        #expect(text.contains(##"tap "acme/tools", "https://git.acme.dev/\#{x}.git""##))
        #expect(text.hasPrefix("# Two lines\n\n"), "a header never spills into a second line")
        let read = AppList(parsing: text)
        #expect(read.entries == [.cask("firefox")])
    }
}

// MARK: - Export, planning, installing

@MainActor
@Suite(.timeLimit(.minutes(1))) struct AppListModelTests {
    private let openai = AppID.cask("openai/tools/openai")

    private func model(homebrew: any PackageBackend = TapBackend(), catalog: ListCatalog = ListCatalog()) -> HopperyModel {
        HopperyModel.previewReplacing(catalog: catalog,
                                        backends: [.homebrew: homebrew, .zerobrew: ScriptedBackend(kind: .zerobrew)])
    }

    private func package(_ id: AppID, _ source: SourceID, dependency: Bool = false) -> InstalledPackage {
        InstalledPackage(appID: id, sourceID: source, token: id.token, kind: id.kind, installedVersion: "1.0",
                         isDependency: dependency)
    }

    // MARK: Export

    @Test func exportListsWhatThePersonInstalledWithItsTaps() throws {
        let model = model()
        model.installed = Dictionary(uniqueKeysWithValues: [
            package(.cask("firefox"), .homebrew),
            package(.formula("jq"), .zerobrew),
            package(.formula("oniguruma"), .homebrew, dependency: true),
            package(openai, .homebrew),
            package(.formula("acme/tools/tart"), .homebrew),
        ].map { ($0.appID, $0) })
        model.tapCatalog = TapCatalog(taps: [
            // GitHub's default remote isn't written; the trust is, as `brew bundle dump` does.
            HomebrewTap(name: "openai/tools", remote: "https://github.com/openai/homebrew-tools", isTrusted: true),
            HomebrewTap(name: "acme/tools", remote: "https://git.acme.dev/brew/tools.git", isTrusted: false),
        ])
        let date = try #require(ISO8601DateFormatter().date(from: "2026-11-08T12:00:00Z"))

        let text = model.appListFile(origin: "Test Mac", savedAt: date, timeZone: try #require(TimeZone(identifier: "UTC")))

        #expect(text == """
            # 2 apps and 2 command line tools from Test Mac, saved by Hoppery on November 8, 2026.
            # To install them on another Mac, open this file there with Hoppery.

            tap "acme/tools", "https://git.acme.dev/brew/tools.git"
            tap "openai/tools", trusted: true
            brew "acme/tools/tart"
            brew "jq"
            cask "firefox"
            cask "openai/tools/openai"

            """)
        // What was written reads back as the same list.
        let read = AppList(parsing: text)
        let exported = model.exportedAppList()
        #expect(Set(read.entries) == Set(exported.entries))
        #expect(Set(read.taps) == Set(exported.taps))
        #expect(!read.entries.contains(.formula("oniguruma")), "dependencies stay out")
    }

    // MARK: Planning

    @Test func planSaysWhatEachEntryIsOnThisMac() throws {
        let model = model()
        let list = AppList(parsing: """
            tap "openai/tools"
            brew "jq"
            brew "ripgrep"
            cask "firefox"
            cask "raycast"
            cask "not-a-real-app"
            cask "openai/tools/openai"
            """)
        func status(_ key: String) -> AppListPlanItem.Status? {
            model.appListPlan(list).first { $0.id == key }?.status
        }

        #expect(status("cask:firefox") == .installed)
        #expect(status("formula:jq") == .installed, "installed also outside expert mode")
        #expect(status("cask:raycast") == .available)
        #expect(status("cask:not-a-real-app") == .notInHoppery)
        #expect(status("formula:ripgrep") == .needsExpertMode)
        #expect(status("cask:openai/tools/openai") == .needsTap("openai/tools"), "a developer's source, for everyone")
        let raycast = try #require(model.appListPlan(list).first { $0.id == "cask:raycast" })
        #expect(raycast.name == "Raycast")
        #expect(!raycast.isCommandLine)

        model.preferences.expertMode = true
        #expect(status("formula:ripgrep") == .available)

        // Homebrew isn't on this Mac: its apps wait for it, and say so once it's known.
        model.managerStatus[.homebrew] = .unknown
        #expect(status("cask:raycast") == .checking)
        model.managerStatus[.homebrew] = .notInstalled
        #expect(status("cask:raycast") == .needsManager(.homebrew))
        #expect(status("cask:openai/tools/openai") == .needsManager(.homebrew))
        #expect(status("cask:firefox") == .installed)

        // Before the installed apps are known, nothing is called unknown.
        model.hasLoadedInstalled = false
        #expect(status("cask:not-a-real-app") == .checking)
    }

    // MARK: Installing

    @Test func installStartsTheChosenAppsOnly() async throws {
        let backend = TapBackend()
        let model = model(homebrew: backend)
        let list = AppList(entries: [.cask("firefox"), .cask("raycast"), .cask("obsidian"), .cask("maccy"),
                                     .cask("not-a-real-app")])
        let chosen = model.appListPlan(list).filter { $0.status.isSelectable && $0.id != "cask:maccy" }

        let result = await model.installFromList(chosen)

        #expect(result.started == [.cask("raycast"), .cask("obsidian")])
        #expect(result.failures.isEmpty)
        let operations = try result.started.map { try #require(model.activeOperation(for: $0)) }
        await model.wait(for: operations)
        #expect(backend.calls == ["install raycast", "install obsidian"], "one after another, in Homebrew's lane")
        #expect(model.operations.allSatisfy { $0.appID != .cask("maccy") && $0.appID != .cask("firefox") })
    }

    @Test func installAddsAndTrustsATapFirst() async throws {
        let backend = TapBackend()
        let model = model(homebrew: backend, catalog: ListCatalog(tapCasks: ["openai/tools": [openai.token]]))
        let list = AppList(parsing: """
            tap "openai/tools"
            cask "openai/tools/openai"
            """)
        let plan = model.appListPlan(list)
        #expect(plan.map(\.status) == [.needsTap("openai/tools")])

        let result = await model.installFromList(plan, taps: list.taps)

        #expect(result.failures.isEmpty)
        #expect(result.started == [openai])
        let operation = try #require(model.activeOperation(for: openai))
        await model.wait(for: [operation])
        #expect(backend.calls == ["tap openai/tools", "trust openai/tools", "install openai/tools/openai"])
    }

    @Test func aSourceThatCantBeAddedSkipsItsAppsAndSaysSo() async {
        let model = model()
        // Homebrew's own taps come with Homebrew; Hoppery doesn't add them.
        let item = AppListPlanItem(entry: .cask("homebrew/cask/x"), appID: .cask("homebrew/cask/x"), name: "X",
                                   isCommandLine: false, status: .needsTap("homebrew/cask"))

        let result = await model.installFromList([item])

        #expect(result.started.isEmpty)
        #expect(result.failures == [
            "homebrew/cask: Couldn’t add it because Homebrew’s own apps and tools are already in Hoppery.",
        ])
        #expect(model.operations.isEmpty)
    }
}
