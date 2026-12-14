//
//  HomebrewJSONTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("Homebrew JSON")
struct HomebrewJSONTests {
    let home = URL(fileURLWithPath: "/Users/tester")

    /// Pretends Firefox (now 156.0.1 after self-updating) and the renamed Sikarugir app exist.
    let fakeApps: @Sendable (URL) -> AppBundleInfo? = { url in
        switch url.path {
        case "/Applications/Firefox.app":
            AppBundleInfo(url: url, version: "156.0.1", bundleIdentifier: "org.mozilla.firefox")
        case "/Applications/Sikarugir Creator.app":
            AppBundleInfo(url: url, version: "1.0", bundleIdentifier: "com.sikarugir.creator")
        default:
            nil
        }
    }

    @Test("Decodes installed formulae and casks")
    func decodeInstalled() throws {
        let response = try HomebrewInfoResponse.decode(Fixtures.brewInfoInstalledJSON)
        #expect(response.formulae.map(\.canonicalToken) == ["a52dec", "cameroncooke/axe/axe", "actionlint"])
        #expect(response.casks.map(\.canonicalToken) == ["firefox", "sikarugir-app/sikarugir/sikarugir", "codex", "chatgpt"])
        #expect(response.casks.map(\.autoUpdates) == [true, false, false, true])

        let firefox = try #require(response.casks.first)
        #expect(firefox.artifacts.filter(\.isApp).first?.appLocations(home: home).map(\.path)
                == ["/Applications/Firefox.app", "/Users/tester/Applications/Firefox.app"])

        let sikarugir = try #require(response.casks.first { $0.token == "sikarugir" })
        let app = try #require(sikarugir.artifacts.first { $0.isApp })
        #expect(app.appSources == ["Creator.app"])
        #expect(app.appTarget == "Sikarugir Creator.app")
        #expect(app.resolvedTarget == "/Applications/Sikarugir Creator.app")

        let codex = try #require(response.casks.first { $0.token == "codex" })
        #expect(!codex.artifacts.contains { $0.isApp })
    }

    @Test("Casks report the real app version, falling back to the Caskroom version")
    func caskMapping() throws {
        let response = try HomebrewInfoResponse.decode(Fixtures.brewInfoInstalledJSON)
        let packages = response.casks.map { HomebrewMapping.installedPackage($0, home: home, readApp: fakeApps) }

        let firefox = try #require(packages.first { $0.token == "firefox" })
        #expect(firefox.appID == .cask("firefox"))
        #expect(firefox.installedVersion == "156.0.1")
        #expect(firefox.bundleIdentifier == "org.mozilla.firefox")
        #expect(firefox.appPath?.path == "/Applications/Firefox.app")
        #expect(firefox.installedAt == Date(timeIntervalSince1970: 1_745_264_730))
        #expect(firefox.sourceID == .homebrew)

        let chatgpt = try #require(packages.first { $0.token == "chatgpt" })
        #expect(chatgpt.installedVersion == "1.2024.346")
        #expect(chatgpt.appPath == nil)

        let sikarugir = try #require(packages.first { $0.token.hasSuffix("sikarugir") })
        #expect(sikarugir.appID.rawValue == "cask:sikarugir-app/sikarugir/sikarugir")
        #expect(sikarugir.bundleIdentifier == "com.sikarugir.creator")
    }

    /// A cask Homebrew disabled is left out of the catalog, so its name and that it's retired come only from
    /// `brew info --installed`.
    @Test("Installed casks and formulae carry Homebrew's name and whether it retired them")
    func retiredPackages() throws {
        let json = #"""
        {"formulae":[{"name":"python@3.10","full_name":"python@3.10","tap":"homebrew/core","installed":[{"version":"3.10.18","installed_on_request":true}],"linked_keg":"3.10.18","deprecated":true,"deprecation_reason":"unsupported"}],
         "casks":[{"token":"ultimate-vocal-remover","full_token":"ultimate-vocal-remover","tap":"homebrew/cask","name":["Ultimate Vocal Remover"],"installed":"5.6","artifacts":[{"app":["Ultimate Vocal Remover.app"]}],"disabled":true,"disable_reason":"unsigned"},
                  {"token":"firefox","full_token":"firefox","tap":"homebrew/cask","name":["Mozilla Firefox"],"installed":"145.0","artifacts":[],"deprecated":false,"disabled":false}]}
        """#
        let response = try HomebrewInfoResponse.decode(json)
        let casks = response.casks.map { HomebrewMapping.installedPackage($0, home: URL(fileURLWithPath: "/tmp"), readApp: { _ in nil }) }
        #expect(casks[0].displayName == "Ultimate Vocal Remover")
        #expect(casks[0].retirement == Retirement(reason: "unsigned", isDisabled: true))
        #expect(casks[1].retirement == nil)
        let formula = try #require(response.formulae.compactMap(HomebrewMapping.installedPackage).first)
        #expect(formula.retirement == Retirement(reason: "unsupported", isDisabled: false))
    }

    @Test("Formulae: active keg, dependency flag, tap names")
    func formulaMapping() throws {
        let response = try HomebrewInfoResponse.decode(Fixtures.brewInfoInstalledJSON)
        let packages = response.formulae.compactMap(HomebrewMapping.installedPackage)
        #expect(packages.map(\.appID) == [.formula("a52dec"), .formula("cameroncooke/axe/axe"), .formula("actionlint")])
        #expect(packages.map(\.isDependency) == [true, false, false])
        #expect(packages.map(\.installedVersion) == ["0.8.0", "1.7.1", "1.7.12"])
        #expect(packages.allSatisfy { $0.kind == .formula })
    }

    @Test("Outdated: stale Caskroom versions are dropped, auto_updates casks are always flagged")
    func outdatedMapping() throws {
        let response = try HomebrewOutdatedResponse.decode(Fixtures.brewOutdatedGreedyJSON)
        let casks: [String: InstalledCaskInfo] = [
            "firefox": InstalledCaskInfo(token: "firefox", appVersion: "156.0.1", autoUpdates: true),
            "discord": InstalledCaskInfo(token: "discord", appVersion: "0.0.422", autoUpdates: true),
            "steam": InstalledCaskInfo(token: "steam", appVersion: "6.1", autoUpdates: true),
            "chatgpt": InstalledCaskInfo(token: "chatgpt", appVersion: nil, autoUpdates: true),
            "applite": InstalledCaskInfo(token: "applite", appVersion: "1.3.1", autoUpdates: true),
        ]

        let updates = HomebrewMapping.pendingUpdates(response, casks: casks)
        #expect(updates.map(\.appID) == [.cask("applite"), .cask("chatgpt"), .cask("firefox"),
                                         .formula("ada-url"), .formula("cameroncooke/axe/axe")])
        let firefox = try #require(updates.first { $0.token == "firefox" })
        #expect(firefox.installedVersion == "156.0.1")
        #expect(firefox.availableVersion == "160.0")
        let chatgpt = try #require(updates.first { $0.token == "chatgpt" })
        #expect(chatgpt.installedVersion == "1.2024.346")
        let ada = try #require(updates.first { $0.token == "ada-url" })
        #expect(ada.installedVersion == "4.0.0")
        #expect(ada.availableVersion == "4.0.0_1")
        #expect(!ada.isSelfUpdating)

        // Homebrew 7 lists stale auto_updates casks even without --greedy-auto-updates; automatic updates
        // must still skip them, so they're flagged whatever mode produced the list.
        #expect(updates.filter(\.isSelfUpdating).map(\.token) == ["applite", "chatgpt", "firefox"])
        let unflagged = casks.mapValues { InstalledCaskInfo(token: $0.token, appVersion: $0.appVersion, autoUpdates: false) }
        #expect(HomebrewMapping.pendingUpdates(response, casks: unflagged).allSatisfy { !$0.isSelfUpdating })
    }

    @Test("Outdated: a cask is dropped only when its app updated itself past the Caskroom version", arguments: [
        // (installed in Caskroom, real app version, current version, kept)
        ("7.0.2,11016", "7.0.2", "7.0.2,11020", true),            // build-only bump
        ("26.1.1-57288", "26.1.1", "26.1.1-57300", true),          // "-build" bump
        ("3.0.0-alpha13", "3.0.0-alpha13", "3.0.0-alpha14", true), // prerelease bump
        ("0.0.334", "0.0.422", "0.0.422", false),                  // discord updated itself
        ("4.0", "6.1", "6.1,1787598634,984652b88a9737e3f4e77c656d9ffa67d5042c2c", false), // steam
        ("137.0.2", "156.0.1", "160.0", true),                     // updated itself, still behind
    ])
    func outdatedRealVersionFilter(installed: String, real: String, current: String, kept: Bool) throws {
        let json = """
        {"formulae": [], "casks": [{"name": "app", "installed_versions": ["\(installed)"], "current_version": "\(current)", "pinned": false}]}
        """
        let response = try HomebrewOutdatedResponse.decode(json)
        let casks = ["app": InstalledCaskInfo(token: "app", appVersion: real, autoUpdates: false)]
        #expect(HomebrewMapping.pendingUpdates(response, casks: casks).isEmpty == !kept)
    }

    @Test("Casks whose upgrade runs sudo are recognised by their artifacts", arguments: [
        // zoom: an installer package, and uninstall steps as root
        (#"[{"uninstall": [{"launchctl": ["us.zoom.updater"], "signal": ["KILL", "us.zoom.xos"], "pkgutil": "us.zoom.pkg.videomeeting", "delete": ["/Applications/zoom.us.app"]}]}, {"pkg": ["zoomusInstallerFull.pkg"]}, {"zap": [{"trash": ["~/.zoomus"]}]}]"#, true),
        (#"[{"pkg": ["Installer.pkg", {"choices": []}]}]"#, true),
        (#"[{"installer": [{"script": {"executable": "Setup.app/Contents/MacOS/Setup", "args": ["--silent"], "sudo": true}}]}]"#, true),
        (#"[{"installer": [{"manual": "Install Tool.app"}]}]"#, true),
        (#"[{"uninstall": [{"launchctl": "com.example.agent"}]}, {"app": ["Example.app"]}]"#, true),
        (#"[{"uninstall": [{"script": {"executable": "uninstall.sh", "sudo": true}}]}, {"app": ["Example.app"]}]"#, true),
        (#"[{"uninstall": [{"early_script": {"executable": "stop.sh", "sudo": true}}]}, {"app": ["Example.app"]}]"#, true),
        // firefox: quitting the app needs nothing special
        (#"[{"uninstall": [{"quit": "org.mozilla.firefox"}]}, {"app": ["Firefox.app"], "target": "/Applications/Firefox.app"}]"#, false),
        (#"[{"uninstall": [{"script": {"executable": "uninstall.sh"}, "quit": "com.example.app", "login_item": "Example"}]}, {"app": ["Example.app"]}]"#, false),
        (#"[{"binary": ["bin/codex"], "target": "/opt/homebrew/bin/codex"}, {"zap": [{"delete": "/Library/Logs/example.log"}]}]"#, false),
    ])
    func caskNeedsAdministrator(artifacts: String, needsAdministrator: Bool) throws {
        let json = #"{"casks": [{"token": "example", "artifacts": "# + artifacts + "}]}"
        let cask = try #require(try HomebrewInfoResponse.decode(json).casks.first)
        #expect(cask.artifacts.contains(where: \.needsAdministrator) == needsAdministrator)
    }

    @Test("Tolerates stray output before the JSON and broken entries")
    func lenientDecoding() throws {
        let text = """
        Warning: Treating sikarugir as a cask.
        {"formulae": [{"full_name": "missing-name"}, {"name": "jq", "installed": [{"version": "1.8.1"}]}], "casks": []}
        """
        let response = try HomebrewInfoResponse.decode(text)
        #expect(response.formulae.map(\.name) == ["jq"])
        #expect(response.formulae.first?.activeKeg?.version == "1.8.1")
        #expect(throws: (any Error).self) { try HomebrewInfoResponse.decode("Error: something broke") }
    }
}
