//
//  ModelTypesTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import Foundation
import Testing
@testable import BrewCore

// MARK: - Identifiers

@Suite struct IdentifierTests {
    @Test func appIDRoundTrip() {
        let id = AppID.cask("Firefox")
        #expect(id.rawValue == "cask:firefox")
        #expect(id.kind == .cask)
        #expect(id.token == "firefox")
        #expect(AppID.cask("openai/tools/openai").token == "openai/tools/openai")
        #expect(AppID(rawValue: "formula:python@3.13").kind == .formula)
    }

    @Test func unknownCategoryDecodes() throws {
        let data = Data(#"["quantum-tools","browsers"]"#.utf8)
        let categories = try JSONDecoder().decode([AppCategory].self, from: data)
        #expect(categories[0].title == "Quantum Tools")
        #expect(categories[1] == .browsers)
    }
}

// MARK: - Versions

@Suite struct VersionComparatorTests {
    @Test(arguments: [
        ("1.10", "1.9", ComparisonResult.orderedDescending),
        ("1.0", "1.0.0", .orderedSame),
        ("1.0", "1.0b1", .orderedDescending),
        ("1.0b2", "1.0b1", .orderedDescending),
        ("2.0", "10.0", .orderedAscending),
        ("1.0-beta", "1.0", .orderedSame),
        ("v3.6.6", "3.6.4", .orderedDescending),
        ("160.0", "156.0.1", .orderedDescending),
        ("0.92", "0.92", .orderedSame),
        ("1.2.3.4", "1.2.3", .orderedDescending),
        ("00012", "12", .orderedSame),
    ])
    func compare(lhs: String, rhs: String, expected: ComparisonResult) {
        #expect(VersionComparator.compare(lhs, rhs) == expected)
    }

    @Test func marketingStripsBuildSuffixes() {
        #expect(VersionComparator.marketing("5.2.1,1234") == "5.2.1")
        #expect(VersionComparator.marketing("1.7.1_2") == "1.7.1")
        #expect(VersionComparator.marketing("latest") == "latest")
    }

    @Test func releaseTagMatching() {
        func enrichment(_ tag: String?) -> AppEnrichment { AppEnrichment(latestReleaseVersion: tag) }
        #expect(enrichment("v1.4.2").latestReleaseMatches("1.4.2,1234"))
        #expect(enrichment("V2.0").latestReleaseMatches("2.0.0"))
        #expect(enrichment("0.92").latestReleaseMatches("0.92"))
        #expect(!enrichment("v1.4.2").latestReleaseMatches("1.4.3"))
        #expect(!enrichment("nightly").latestReleaseMatches("1.0"))
        #expect(!enrichment("v1.0").latestReleaseMatches(nil))
        #expect(!enrichment(nil).latestReleaseMatches("1.0"))
        #expect(!enrichment("v").latestReleaseMatches("1.0"))
    }
}

// MARK: - Catalog

@Suite struct CatalogDecodingTests {
    @Test func datesInHopperyJSON() throws {
        let decode = { (text: String) in try? JSONDecoder.brew.decode(Date.self, from: Data(#""\#(text)""#.utf8)) }
        let midnightUTC = Date(timeIntervalSince1970: 1_783_382_400)
        let halfPastNineUTC = Date(timeIntervalSince1970: 1_783_589_400)
        #expect(decode("2026-07-07") == midnightUTC, "a plain date is midnight UTC")
        #expect(decode("2026-07-09T09:30:00Z") == halfPastNineUTC)
        #expect(decode("2026-07-09T10:30:00+0100") == halfPastNineUTC)
        #expect(decode("2026-07-09T10:30:00+01:00") == halfPastNineUTC)
        #expect(decode("2026-07-09T09:30:00.250Z") == halfPastNineUTC.addingTimeInterval(0.25))
        #expect(decode("2026-07-09T09:30:00") == nil, "a date-time needs its time zone")
    }

    @Test func curatedCatalogToleratesMissingKeys() throws {
        let catalog = try JSONDecoder.brew.decode(CuratedCatalog.self, from: Data(#"{"apps":{"cask:firefox":{"subtitle":"Browser"}}}"#.utf8))
        #expect(catalog.schemaVersion == 1)
        #expect(catalog.apps["cask:firefox"]?.subtitle == "Browser")
        #expect(catalog.collections.isEmpty)
    }

    @Test func editorialUsesAppsKey() throws {
        let json = #"{"id":"x","title":"T","apps":["cask:firefox","formula:jq"],"style":"list"}"#
        let collection = try JSONDecoder.brew.decode(EditorialCollection.self, from: Data(json.utf8))
        #expect(collection.appIDs == [.cask("firefox"), .formula("jq")])
    }
}

// MARK: - Install state

@Suite struct InstallStateTests {
    /// An app that is being updated or removed is still there; one that is being installed isn't yet.
    @Test(arguments: [
        (InstallState.notInstalled, false),
        (.queued(.install), false),
        (.working(.install, progress: 0.5), false),
        (.queued(.update), true),
        (.working(.uninstall, progress: nil), true),
        (.installed(version: "1.0"), true),
        (.updateAvailable(installed: "1.0", available: "1.1"), true),
        (.installedExternally, true),
    ])
    func isInstalled(state: InstallState, expected: Bool) {
        #expect(state.isInstalled == expected)
    }

    @Test func onlyQueuedAndRunningWorkIsBusy() {
        #expect(InstallState.queued(.install).isBusy && InstallState.working(.update, progress: nil).isBusy)
        #expect(!InstallState.installed(version: nil).isBusy && !InstallState.notInstalled.isBusy)
    }
}

// MARK: - Routes

@Suite struct RouteTests {
    @Test func aSearchScopeIncludesItsOwnKind() {
        #expect(SearchScope.all.includes(.cask) && SearchScope.all.includes(.formula))
        #expect(SearchScope.kind(.formula).includes(.formula) && !SearchScope.kind(.formula).includes(.cask))
        let ids = Set([SearchScope.all, .kind(.cask), .kind(.formula)].map(\.id))
        #expect(ids.count == 3)
    }

    @Test func theFormulaeHaveTheirOwnSideOfTheSidebar() {
        let formulaSide: [SidebarItem] = [.charts(.formula), .categories(.formula), .category(.developerTools, .formula)]
        let other: [SidebarItem] = [.discover, .charts(.cask), .categories(.cask), .category(.developerTools, .cask),
                                    .updates, .installed, .otherMacs, .homebrew]
        let onFormulaSide = formulaSide.map(\.isFormulaSide)
        let wronglyThere = other.filter(\.isFormulaSide)
        #expect(onFormulaSide == [true, true, true])
        #expect(wronglyThere.isEmpty)
    }
}
