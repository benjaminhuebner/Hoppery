//
//  TapMergeTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.11.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

/// Packages of third-party taps in the snapshot. The `brew info --json=v2` documents are real output, trimmed to the
/// keys Hoppery reads: two formulae of openai/tools, and an installed cask as `brew info --installed` prints it.
@Suite("Tap packages in the snapshot")
struct TapMergeTests {
    static let toolsFormulae = Data(#"""
    {"formulae":[{"name":"tart","full_name":"openai/tools/tart","tap":"openai/tools","oldnames":[],"aliases":[],"desc":"Run macOS and Linux VMs on Apple Hardware","license":"FSL-1.1-ALv2","homepage":"https://github.com/openai/tart","versions":{"stable":"2.42.0","head":null,"bottle":false},"urls":{"stable":{"url":"https://github.com/openai/tart/releases/download/2.42.0/tart.tar.gz"}},"dependencies":["openai/tools/softnet"],"requirements":[{"name":"macos","cask":null,"download":null,"version":"13","contexts":[],"specs":["stable"]}],"caveats":null,"deprecated":false,"disabled":false},{"name":"softnet","full_name":"openai/tools/softnet","tap":"openai/tools","oldnames":[],"aliases":[],"desc":"Software networking with isolation for Tart","license":null,"homepage":"https://github.com/openai/softnet","versions":{"stable":"0.26.0","head":null,"bottle":false},"urls":{"stable":{"url":"https://github.com/openai/softnet/releases/download/0.26.0/softnet.tar.gz"}},"dependencies":[],"requirements":[],"caveats":null,"deprecated":false,"disabled":false}],"casks":[]}
    """#.utf8)

    static let sikarugirCask = Data(#"""
    {"formulae":[],"casks":[{"token":"sikarugir","full_token":"sikarugir-app/sikarugir/sikarugir","old_tokens":[],"tap":"sikarugir-app/sikarugir","name":[],"desc":null,"homepage":null,"url":"","version":"1.0","sha256":"","artifacts":[{"app":["Creator.app",{"target":"Sikarugir Creator.app"}],"target":"/Applications/Sikarugir Creator.app"},{"zap":[{"trash":["~/Library/Application Support/Sikarugir"]}]}],"caveats":null,"depends_on":{},"auto_updates":null,"deprecated":false,"disabled":false}]}
    """#.utf8)

    static var tapCatalog: TapCatalog {
        TapCatalog(
            taps: [
                HomebrewTap(name: "openai/tools", remote: "https://github.com/openai/homebrew-tools", isTrusted: false,
                            formulaNames: ["openai/tools/softnet", "openai/tools/tart", "openai/tools/orchard"],
                            caskTokens: ["openai/tools/openai"],
                            trustedPackages: ["openai/tools/softnet", "openai/tools/tart"]),
                HomebrewTap(name: "sikarugir-app/sikarugir", isTrusted: true,
                            caskTokens: ["sikarugir-app/sikarugir/sikarugir"]),
            ],
            details: [
                TapCatalog.detailsKey(tap: "openai/tools", kind: .formula): toolsFormulae,
                TapCatalog.detailsKey(tap: "sikarugir-app/sikarugir", kind: .cask): sikarugirCask,
            ],
            refreshedAt: .now)
    }

    private func merge(sources: [PackageSource] = Fixtures.bothOn, cli: Bool = true,
                       casks: [HomebrewPackage] = [], formulae: [HomebrewPackage] = [],
                       analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [:]) -> CatalogSnapshot {
        var input = Fixtures.input(sources: sources, cli: cli)
        input.tapCatalog = Self.tapCatalog
        let sources = CatalogSources(casks: PackageIndex(packages: casks, renamed: [:]),
                                     formulae: PackageIndex(packages: formulae, renamed: [:]), analytics: analytics)
        return CatalogMerger(input: input, sources: sources).merge().snapshot
    }

    /// A cask whose homepage is its own site; only the download is on GitHub.
    static let smugglerCask = Data(#"""
    {"formulae":[],"casks":[{"token":"smuggler","full_token":"benjaminhuebner/tap/smuggler","old_tokens":[],"tap":"benjaminhuebner/tap","name":["Smuggler"],"desc":"Utility to remove the quarantine attribute from downloaded files","homepage":"https://smuggler.benjaminhuebner.com/","url":"https://github.com/benjaminhuebner/Smuggler/releases/download/v1.1/Smuggler.dmg","version":"1.1","sha256":"0de01a5b","artifacts":[{"uninstall":[{"quit":"com.benjaminhuebner.Smuggler"}]},{"app":["Smuggler.app"]},{"zap":[{"trash":["~/Library/Caches/com.benjaminhuebner.Smuggler"]}]}],"caveats":null,"depends_on":{"macos":{">=":["26"]}},"auto_updates":true,"deprecated":false,"disabled":false}]}
    """#.utf8)

    @Test func aTapPackagesDownloadAddressReachesTheProductPagesLookups() throws {
        var input = Fixtures.input(cli: true)
        input.tapCatalog = Self.tapCatalog
        input.tapCatalog.taps.append(HomebrewTap(name: "benjaminhuebner/tap", isTrusted: true,
                                                 caskTokens: ["benjaminhuebner/tap/smuggler"]))
        input.tapCatalog.details[TapCatalog.detailsKey(tap: "benjaminhuebner/tap", kind: .cask)] = Self.smugglerCask
        let merged = CatalogMerger(input: input, sources: CatalogSources(
            casks: PackageIndex(packages: [], renamed: [:]), formulae: PackageIndex(packages: [], renamed: [:]))).merge()

        // Its homepage says nothing about GitHub; the download does.
        let smuggler = AppID.cask("benjaminhuebner/tap/smuggler")
        let download = URL(string: "https://github.com/benjaminhuebner/Smuggler/releases/download/v1.1/Smuggler.dmg")
        #expect(merged.downloadURLs[smuggler] == download)
        #expect(merged.caskDownloadURLs[smuggler] == download, "the download size is asked there too")
        let app = try #require(merged.snapshot.app(smuggler))
        #expect(app.homepage?.host() == "smuggler.benjaminhuebner.com")
        #expect(app.repository?.absoluteString == "https://github.com/benjaminhuebner/Smuggler")
        #expect(app.autoUpdates)

        // A formula's download counts for GitHub, never for a cask's download size.
        let tart = AppID.formula("openai/tools/tart")
        #expect(merged.downloadURLs[tart]?.host() == "github.com")
        #expect(merged.caskDownloadURLs[tart] == nil)
        #expect(merged.snapshot.app(tart)?.repository?.absoluteString == "https://github.com/openai/tart")
        // Listed by name only (its tap isn't trusted): nothing is known about it.
        #expect(merged.downloadURLs[.cask("openai/tools/openai")] == nil)
        #expect(merged.snapshot.app(.cask("openai/tools/openai"))?.repository == nil)
    }

    @Test func describedPackagesComeFromHomebrewOnlyByTheirFullNames() throws {
        // Homebrew's own `tart` exists too: a tap's package of the same short name is a different entry.
        let snapshot = merge(formulae: [Fixtures.formula("tart")])
        let tart = try #require(snapshot.app(.formula("openai/tools/tart")))
        #expect(tart.name == "tart")
        #expect(tart.summary == "Run macOS and Linux VMs on Apple Hardware")
        #expect(tart.version == "2.42.0")
        #expect(tart.minimumSystemVersion == "13")
        #expect(tart.dependencies == ["openai/tools/softnet"])
        #expect(tart.isCommandLine)
        // zerobrew is first in the default order and installs formulae, but not from taps.
        #expect(tart.offers.map(\.sourceID) == [.homebrew])
        #expect(tart.offers.first?.token == "openai/tools/tart")
        #expect(tart.offers.first?.sourceName == "Homebrew (openai/tools)")
        #expect(snapshot.app(.formula("tart"))?.offers.map(\.sourceID) == [.zerobrew, .homebrew])
    }

    @Test func untrustedPackagesAreListedByNameOnly() throws {
        let snapshot = merge()
        let openai = try #require(snapshot.app(.cask("openai/tools/openai")))
        #expect(openai.name == "openai")
        #expect(openai.version == nil && openai.summary == nil)
        #expect(!openai.isCommandLine)
        #expect(openai.offers.map(\.token) == ["openai/tools/openai"])
        #expect(snapshot.app(.formula("openai/tools/orchard"))?.name == "orchard")
        #expect(openai.searchText.contains("openai/tools/openai"))
    }

    @Test func caskDetailsGiveTheAppAndItsLeftovers() throws {
        let sikarugir = try #require(merge().app(.cask("sikarugir-app/sikarugir/sikarugir")))
        #expect(sikarugir.name == "sikarugir")
        #expect(sikarugir.appArtifacts == ["Sikarugir Creator.app"])
        #expect(sikarugir.declaredLeftovers == ["~/Library/Application Support/Sikarugir"])
        #expect(sikarugir.hasDeepUninstall)
        #expect(!sikarugir.isCommandLine)
        #expect(sikarugir.iconURL == nil, "no CaskFlow icon: CaskFlow knows Homebrew's own `sikarugir`, if any")
    }

    @Test func tapPackagesStayOffCategoriesAndCharts() throws {
        let analytics: [AnalyticsEndpoint: [ChartPeriod: AnalyticsTable]] = [
            .caskInstall: [.days30: AnalyticsTable(rows: [.init(token: "openai/tools/openai", rank: 1, count: 900),
                                                          .init(token: "rectangle", rank: 2, count: 500)],
                                                   totalCount: 10_000)],
            .installOnRequest: [.days30: AnalyticsTable(rows: [.init(token: "openai/tools/tart", rank: 1, count: 70)],
                                                        totalCount: 1_000)],
        ]
        let snapshot = merge(casks: [Fixtures.cask("rectangle")], analytics: analytics)
        let indexed = Set(snapshot.categoryIndex.values.joined())
        #expect(!indexed.contains { $0.tap != nil })
        #expect(snapshot.analytics[.topCasks]?[.days30]?.map(\.id) == [.cask("rectangle")])
        #expect(snapshot.analytics[.topFormulae]?[.days30] == nil)
        #expect(snapshot.app(.cask("openai/tools/openai"))?.categories == [])
    }

    @Test func formulaeOnlyWithCommandLineToolsAndOffersOnlyWithHomebrewOn() throws {
        let noCLI = merge(cli: false)
        #expect(noCLI.app(.formula("openai/tools/tart")) == nil)
        #expect(noCLI.app(.cask("openai/tools/openai")) != nil)

        var homebrewOff = PackageSource.homebrew
        homebrewOff.isEnabled = false
        let off = merge(sources: [.zerobrew, homebrewOff])
        #expect(off.app(.cask("openai/tools/openai"))?.offers.isEmpty == true)
    }

    @Test func detailsDecodeByFullName() {
        let entries = TapPackages.decode(Self.toolsFormulae)
        #expect(Set(entries.keys) == ["openai/tools/tart", "openai/tools/softnet"])
        #expect(entries["openai/tools/tart"]?.package.token == "tart")
        #expect(TapPackages.decode(Data("not json".utf8)).isEmpty)
    }

    /// nikitabobko/tap keeps old versions of AeroSpace next to it, all named "AeroSpace".
    @Test func versionsOfOneAppInATapGetTheirOwnNames() {
        func app(_ token: String) -> CatalogApp {
            CatalogApp(id: .cask("nikitabobko/tap/\(token)"), kind: .cask, name: "AeroSpace")
        }
        var apps = Dictionary(uniqueKeysWithValues: ["aerospace", "aerospace@0.15.2", "aerospace-dev"].map {
            (AppID.cask("nikitabobko/tap/\($0)"), app($0))
        })
        apps[.cask("other/tap/aerospace")] = CatalogApp(id: .cask("other/tap/aerospace"), kind: .cask, name: "AeroSpace")
        CatalogMerger.distinguishSameNames(in: &apps, tap: "nikitabobko/tap")
        #expect(apps[.cask("nikitabobko/tap/aerospace")]?.name == "AeroSpace")
        #expect(apps[.cask("nikitabobko/tap/aerospace@0.15.2")]?.name == "AeroSpace 0.15.2")
        #expect(apps[.cask("nikitabobko/tap/aerospace-dev")]?.name == "AeroSpace (dev)")
        #expect(apps[.cask("other/tap/aerospace")]?.name == "AeroSpace")
    }
}
