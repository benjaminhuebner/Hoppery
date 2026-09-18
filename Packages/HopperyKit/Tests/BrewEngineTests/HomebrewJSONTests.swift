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
        #expect(casks[0].retirement == "unsigned")
        #expect(casks[1].retirement == nil)
        let formula = try #require(response.formulae.compactMap(HomebrewMapping.installedPackage).first)
        #expect(formula.retirement == "unsupported")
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
}
