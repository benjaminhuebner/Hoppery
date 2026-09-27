//
//  DeclaredLeftoversTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.09.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite("Declared leftovers")
struct DeclaredLeftoversTests {
    /// Homebrew vouches for a cask's `zap` paths: they start checked, except a vendor folder that holds another
    /// declared path (Chrome's `~/Library/Application Support/Google`).
    @Test func caskPathsAreOwnedExceptVendorFolders() {
        let home = ShellEnvironment.homeDirectory.path
        let app = LeftoverItem(url: URL(fileURLWithPath: home + "/Library/Application Support/Google/Chrome"),
                               kind: .applicationSupport)
        let vendor = LeftoverItem(url: URL(fileURLWithPath: home + "/Library/Application Support/Google"),
                                  kind: .applicationSupport)
        let found = LeftoverItem(url: URL(fileURLWithPath: home + "/Library/Caches/Chrome"), kind: .caches)
        let declared = DeclaredLeftovers(caskPaths: ["~/Library/Application Support/Google/Chrome",
                                                     "~/Library/Application Support/Google"])
        let result = declared.classify([app, vendor, found])
        #expect(result.owned == [app.id])
        #expect(result.unclear == [vendor.id])
    }

    @Test func wildcardsMatchInTheLastComponent() {
        let home = ShellEnvironment.homeDirectory.path
        let item = LeftoverItem(url: URL(fileURLWithPath: home + "/Library/Preferences/com.example.tonearm.plist"),
                                kind: .preferences)
        let declared = DeclaredLeftovers(caskPaths: ["~/Library/Preferences/com.example.tonearm*"])
        #expect(declared.classify([item]).owned == [item.id])
    }

    /// The checklist groups items by kind, app-owned folders first and system integration last, each sorted by name.
    @Test func checklistGroupsFollowTheDisplayOrder() {
        let lib = URL(fileURLWithPath: "/Users/x/Library")
        let items = [
            LeftoverItem(url: lib.appending(path: "LaunchAgents/app.kaleidoscope.plist"), kind: .launchAgent),
            LeftoverItem(url: lib.appending(path: "Caches/app.kaleidoscope.v4"), kind: .caches),
            LeftoverItem(url: lib.appending(path: "Caches/Kaleidoscope"), kind: .caches),
            LeftoverItem(url: lib.appending(path: "Containers/app.kaleidoscope.v4"), kind: .containers),
            LeftoverItem(url: lib.appending(path: "Application Support/Kaleidoscope"), kind: .applicationSupport),
        ]
        let groups = LeftoverItem.grouped(items)
        #expect(groups.map(\.kind.title) == ["Files", "Saved Data", "Caches", "Background Items"])
        #expect(groups[2].items.map(\.url.lastPathComponent) == ["app.kaleidoscope.v4", "Kaleidoscope"])
    }
}

/// When Homebrew's own cleanup (zap) runs on top of the items Hoppery moves to the Trash.
@Suite struct PackageCleanupRuleTests {
    private let home = "/Users/someone"

    private func item(_ path: String, _ kind: LeftoverItem.Kind) -> LeftoverItem {
        LeftoverItem(url: URL(fileURLWithPath: home + path), kind: kind)
    }

    @Test func itRunsWhenEverythingThePackageListsIsChecked() {
        let settings = item("/Library/Preferences/com.example.app.plist", .preferences)
        let caches = item("/Library/Caches/com.example.app", .caches)
        let all: Set = [settings.id, caches.id]
        #expect(LeftoverItem.usesPackageCleanup(found: [settings, caches], listedByPackage: all, selection: all))
        #expect(!LeftoverItem.usesPackageCleanup(found: [settings, caches], listedByPackage: all, selection: [settings.id]),
                "something it lists was unchecked: only the checked items go")
        #expect(!LeftoverItem.usesPackageCleanup(found: [], listedByPackage: [], selection: []),
                "nothing found: the app is removed alone")
    }

    /// A sandboxed app: macOS lets nobody move its container, and Homebrew's fallback reaches through the
    /// container's links into the user's Desktop and Downloads.
    @Test func neverForAnAppThatKeepsItsDataInAContainer() {
        let container = item("/Library/Containers/org.p0deje.Maccy", .containers)
        let scripts = item("/Library/Application Scripts/org.p0deje.Maccy", .applicationScripts)
        let all: Set = [container.id, scripts.id]
        #expect(!LeftoverItem.usesPackageCleanup(found: [container, scripts], listedByPackage: all, selection: all))
        let group = item("/Library/Group Containers/group.com.example.app", .groupContainers)
        #expect(!LeftoverItem.usesPackageCleanup(found: [group], listedByPackage: [group.id], selection: [group.id]))
    }
}
