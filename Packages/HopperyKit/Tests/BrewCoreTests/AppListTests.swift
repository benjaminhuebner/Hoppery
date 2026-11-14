//
//  AppListTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Testing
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
@Suite struct AppListModelTests {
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
}
