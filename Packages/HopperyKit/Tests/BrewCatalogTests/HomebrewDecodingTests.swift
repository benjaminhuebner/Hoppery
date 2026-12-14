//
//  HomebrewDecodingTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.07.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

@Suite("Homebrew JSON decoding")
struct HomebrewDecodingTests {
    let index: PackageIndex
    let byToken: [String: HomebrewPackage]

    init() throws {
        index = try HomebrewNormalizer.decodeCasks(Data(Fixtures.casksJSON.utf8))
        byToken = Dictionary(uniqueKeysWithValues: index.packages.map { ($0.token, $0) })
    }

    @Test func dropsFontsDisabledAndMalformedEntries() {
        #expect(Set(byToken.keys) == ["firefox", "rectangle", "thorium-fixture", "codex", "zoom"])
    }

    @Test func firefoxArtifactsZapAndQuit() throws {
        let firefox = try #require(byToken["firefox"])
        #expect(firefox.names == ["Mozilla Firefox"])
        #expect(firefox.version == "160.0")
        #expect(firefox.autoUpdates)
        #expect(firefox.artifactKinds == ["uninstall", "app", "command_wrapper", "zap"])
        #expect(firefox.appArtifacts == ["Firefox.app"])
        #expect(firefox.quitBundleIdentifiers == ["org.mozilla.firefox"])
        #expect(firefox.bundleIdentifiers.first == "org.mozilla.firefox")
        #expect(!firefox.bundleIdentifiers.contains { $0.hasPrefix("com.apple.") })
        #expect(firefox.hasZap)
        #expect(firefox.zapPaths.contains("~/Library/Preferences/org.mozilla.firefox.plist"))
        #expect(!firefox.zapPaths.contains("~/Library/Caches/Mozilla"), "rmdir paths name shared vendor folders")
        #expect(firefox.zapPaths.count == 9)
        #expect(firefox.minimumMacOS == nil)
        #expect(firefox.isGUIApp)
        #expect(!firefox.isCommandLine)
        #expect(firefox.downloadURL?.host() == "download-installer.cdn.mozilla.net")
    }

    @Test func bundleIdentifierHeuristicPrefersMainApp() throws {
        let rectangle = try #require(byToken["rectangle"])
        #expect(rectangle.bundleIdentifiers.first == "com.knollsoft.Rectangle")
        #expect(rectangle.bundleIdentifiers.contains("com.knollsoft.RectangleLauncher"))
        #expect(rectangle.minimumMacOS == "14")
        #expect(rectangle.desc == "Move and resize windows using keyboard shortcuts or snap areas.")
    }

    @Test func renamedAppTargetAndExactMacOSList() throws {
        let thorium = try #require(byToken["thorium-fixture"])
        #expect(thorium.appArtifacts == ["Thorium Browser.app"])
        #expect(thorium.minimumMacOS == "11")
        #expect(thorium.isDeprecated)
        #expect(!thorium.autoUpdates, "null auto_updates decodes as false")
        #expect(thorium.bundleIdentifiers == ["org.chromium.Thorium"], "derived from zap paths only")
        #expect(index.renamed["thorium-old"] == "thorium-fixture")
    }

    @Test("A deprecated cask keeps Homebrew's reason, also when it is the reason of a later disable date")
    func deprecationReason() throws {
        let json = #"""
        [{"token":"unnotarized","name":["Unnotarized"],"version":"1.0","artifacts":[{"app":["Unnotarized.app"]}],
          "deprecated":true,"disabled":false,"deprecation_reason":null,"disable_reason":"fails_gatekeeper_check"},
         {"token":"old","name":["Old"],"version":"1.0","artifacts":[{"app":["Old.app"]}],
          "deprecated":true,"disabled":false,"deprecation_reason":"discontinued"}]
        """#
        let packages = try HomebrewNormalizer.decodeCasks(Data(json.utf8)).packages
        let unnotarized = try #require(packages.first { $0.token == "unnotarized" })
        #expect(unnotarized.retirement == Retirement(reason: "fails_gatekeeper_check", isDisabled: false))
        #expect(unnotarized.retirement?.failsGatekeeper == true)
        let old = try #require(packages.first { $0.token == "old" })
        #expect(old.retirement?.reason == "discontinued")
        #expect(old.retirement?.failsGatekeeper == false)
    }

    @Test func binaryOnlyCaskIsCommandLine() throws {
        let codex = try #require(byToken["codex"])
        #expect(codex.isCommandLine)
        #expect(!codex.isGUIApp)
        #expect(codex.appArtifacts.isEmpty)
        #expect(codex.hasZap)
        #expect(codex.zapPaths.isEmpty, "an rmdir-only zap offers nothing to move to the Trash")
        #expect(codex.caveats == "Run `codex login` first.")
    }

    @Test func pkgCaskKeepsHeterogeneousStanzas() throws {
        let zoom = try #require(byToken["zoom"])
        #expect(zoom.artifactKinds == ["uninstall", "pkg", "postflight_steps", "zap"])
        #expect(zoom.isGUIApp)
        #expect(zoom.quitBundleIdentifiers.isEmpty)
        #expect(zoom.bundleIdentifiers.first == "us.zoom.xos")
        #expect(zoom.zapPaths == ["~/Library/Caches/us.zoom.xos", "~/Library/Preferences/us.zoom.xos.plist", "~/.zoomus"])
    }

    @Test func formulaeDecodeLicenseDependenciesAndRequirements() throws {
        let formulae = try HomebrewNormalizer.decodeFormulae(Data(Fixtures.formulaeJSON.utf8))
        #expect(formulae.packages.map(\.token) == ["jq", "python@3.14"])
        let jq = formulae.packages[0]
        #expect(jq.kind == .formula)
        #expect(jq.version == "1.8.2")
        #expect(jq.license == "MIT")
        #expect(jq.dependencies == ["oniguruma"])
        #expect(jq.downloadURL?.absoluteString == "https://github.com/jqlang/jq/releases/download/jq-1.8.2/jq-1.8.2.tar.gz")
        #expect(jq.isCommandLine)
        let python = formulae.packages[1]
        #expect(python.minimumMacOS == "13")
        #expect(python.caveats == "Python is installed as python3.")
        #expect(formulae.renamed["python3"] == "python@3.14")
        #expect(formulae.renamed["python@3.14-old"] == "python@3.14")
    }

    @Test func linuxOnlyPackagesAreDropped() throws {
        // Shapes from formulae.brew.sh (koreader, apt, llvm@15).
        let casks = try HomebrewNormalizer.decodeCasks(Data(#"""
        [{"token":"koreader","name":["KOReader"],"version":"2026.07.1","depends_on":{"linux":"#<LinuxRequirement:0x1>"},
          "supported_platforms":["x86_64_linux","arm64_linux"],"artifacts":[{"app_image":["koreader.AppImage"]}]},
         {"token":"zeal","name":["Zeal"],"version":"0.7","supported_platforms":["x86_64_linux"],"artifacts":[]},
         {"token":"both","name":["Both"],"version":"1","supported_platforms":["macos","x86_64_linux"],
          "artifacts":[{"app":["Both.app"]}]},
         {"token":"plain","name":["Plain"],"version":"1","depends_on":{"macos":{">=":["14"]}},"artifacts":[{"app":["Plain.app"]}]}]
        """#.utf8))
        #expect(casks.packages.map(\.token) == ["both", "plain"])

        let formulae = try HomebrewNormalizer.decodeFormulae(Data(#"""
        [{"name":"apt","versions":{"stable":"3.0"},"requirements":[{"name":"linux","cask":null,"version":null,"contexts":[]}]},
         {"name":"llvm@15","versions":{"stable":"15.0.7"},
          "requirements":[{"name":"maximum_macos","version":"13","contexts":["build"]}]}]
        """#.utf8))
        #expect(formulae.packages.map(\.token) == ["llvm@15"], "maximum_macos is a build requirement; bottles exist")
    }

    @Test func artifactWithUnexpectedShapesDecodes() throws {
        let json = #"[{"app":"Single.app","target":"/Applications/Single.app"},{"zap":{"trash":"~/x"}},{"weird":42},{}]"#
        let artifacts = try JSONDecoder().decode([Lenient<RawArtifact>].self, from: Data(json.utf8)).compactMap(\.value)
        #expect(artifacts.count == 4)
        #expect(artifacts[0].kind == "app" && artifacts[0].strings == ["Single.app"])
        #expect(artifacts[1].values("trash") == ["~/x"])
        #expect(artifacts[2].kind == "weird" && artifacts[2].strings.isEmpty)
        #expect(artifacts[3].kind == nil)
    }

    @Test func plausibleBundleIdentifiers() {
        #expect(HomebrewNormalizer.isPlausibleBundleID("md.obsidian"))
        #expect(HomebrewNormalizer.isPlausibleBundleID("com.knollsoft.Rectangle"))
        #expect(!HomebrewNormalizer.isPlausibleBundleID("com.apple.Safari"))
        #expect(!HomebrewNormalizer.isPlausibleBundleID("Firefox"))
        #expect(!HomebrewNormalizer.isPlausibleBundleID("org.mozilla.firefox*"))
        #expect(!HomebrewNormalizer.isPlausibleBundleID("2BUA8C4S2C.com.agilebits"))
    }
}
