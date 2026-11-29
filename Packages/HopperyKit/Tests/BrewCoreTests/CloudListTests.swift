//
//  CloudListTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Testing
@testable import BrewCore

/// The lists of the user's Macs in iCloud (`HopperyModel+CloudLists`), with the store in memory.
@MainActor
@Suite struct CloudListTests {
    private static func list(_ id: String, _ entries: [AppList.Entry], updated: Date = .now) -> MacAppList {
        MacAppList(id: id, name: "Mac \(id)", updatedAt: updated, list: AppList(entries: entries).text(header: []))
    }

    @Test func thisMacsListIsWrittenWhenItChangesAndLeavesWhenTurnedOff() throws {
        let cloud = InMemoryAppListCloud()
        let model = HopperyModel.previewReplacing(appListCloud: cloud)

        model.publishAppListToICloud()
        let mine = try #require(cloud.lists().first { $0.id == MacIdentity.id })
        #expect(mine.list == model.exportedAppList().text(header: []))
        #expect(Set(mine.appList.entries) == [.cask("firefox"), .cask("rectangle"), .cask("iterm2"), .formula("jq")])

        // Unchanged: not written again (its date stays).
        model.publishAppListToICloud()
        #expect(cloud.lists().first { $0.id == MacIdentity.id }?.updatedAt == mine.updatedAt)

        // One app less: written again.
        model.installed.removeValue(forKey: .cask("rectangle"))
        model.publishAppListToICloud()
        #expect(cloud.lists().first { $0.id == MacIdentity.id }?.appList.entries.contains(.cask("rectangle")) == false)

        model.setKeepsAppListInICloud(false)
        #expect(cloud.lists().isEmpty)
        model.publishAppListToICloud()
        #expect(cloud.lists().isEmpty, "stays out while turned off")
        model.setKeepsAppListInICloud(true)
        #expect(cloud.lists().count == 1)
    }

    @Test func nothingIsWrittenBeforeTheInstalledAppsAreKnownOrWithoutApps() {
        let cloud = InMemoryAppListCloud([Self.list(MacIdentity.id, [.cask("maccy")])])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.hasLoadedInstalled = false
        model.publishAppListToICloud()
        #expect(cloud.lists().first?.appList.entries == [.cask("maccy")], "an unknown state doesn't replace the list")

        model.hasLoadedInstalled = true
        model.installed = [:]
        model.publishAppListToICloud()
        #expect(cloud.lists().isEmpty, "a Mac without apps from Hoppery has no list")
    }

    @Test func anotherMacsListIsOfferedOnceWhenItHasAppsToInstall() {
        let cloud = InMemoryAppListCloud([
            Self.list("old", [.cask("firefox"), .cask("maccy"), .cask("obsidian")], updated: .now.addingTimeInterval(-60)),
            Self.list("same", [.cask("firefox"), .cask("iterm2")]),
            Self.list(MacIdentity.id, [.cask("firefox")]),
        ])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.startCloudLists()
        #expect(model.otherMacLists.map(\.id) == ["same", "old"], "this Mac's own list isn't among them; newest first")
        #expect(model.installableCount(from: model.otherMacLists[1]) == 2)

        // "same" has nothing this Mac lacks, so "old" is offered.
        #expect(model.cloudListToOffer?.id == "old")
        model.markCloudListsOffered()
        #expect(model.cloudListToOffer == nil)

        model.removeAppListFromICloud("old")
        #expect(model.otherMacLists.map(\.id) == ["same"])
    }

    @Test("The sidebar has On Other Macs exactly while another Mac's list with apps is in iCloud")
    func otherMacsShowsOnlyWhileAnotherMacHasApps() {
        let cloud = InMemoryAppListCloud([Self.list(MacIdentity.id, [.cask("firefox")])])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.startCloudLists()
        #expect(model.canKeepAppListsInICloud)
        #expect(!model.showsOtherMacs, "this Mac's own list isn't another Mac")

        // A Mac that only has a developer's source, no apps: nothing to list.
        cloud.save(MacAppList(id: "sources-only", name: "Mac mini", updatedAt: .now, list: "tap \"acme/apps\"\n"))
        model.reloadCloudLists()
        #expect(!model.showsOtherMacs)

        cloud.save(Self.list("air", [.cask("firefox")]))
        model.reloadCloudLists()
        #expect(model.showsOtherMacs, "also when every app of it is already here: the page says so")

        // Removing the last list (the page's "Remove from iCloud…") takes the page out of the sidebar.
        model.removeAppListFromICloud("air")
        #expect(!model.showsOtherMacs)
    }

    /// One question in this copy's life: not the next Mac right after, and not a Mac that appears later.
    @Test func oneOfferAndNeverAgain() async {
        let cloud = InMemoryAppListCloud([
            Self.list("air", [.cask("maccy")], updated: .now),
            Self.list("studio", [.cask("obsidian")], updated: .now.addingTimeInterval(-60)),
        ])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.startCloudLists()
        #expect(model.cloudListToOffer?.id == "air")
        model.markCloudListsOffered()
        #expect(model.cloudListToOffer == nil, "not the next Mac right after")
        #expect(model.preferences.hasOfferedCloudList)

        cloud.receive(Self.list("new", [.cask("raycast")]))
        for _ in 0..<100 where model.otherMacLists.count < 3 { await Task.yield() }
        #expect(model.otherMacLists.count == 3, "On Other Macs still has every list")
        #expect(model.cloudListToOffer == nil, "a Mac that shows up later isn't offered either")
        #expect(model.cloudListForOnboarding == nil)
    }

    /// The onboarding's last page offers the list before the onboarding is done; the sheet only afterwards.
    @Test func theOnboardingOffersItBeforeItIsDoneAndTheSheetNeverAfterwards() {
        let cloud = InMemoryAppListCloud([Self.list("old", [.cask("maccy")])])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.preferences.hasCompletedOnboarding = false
        model.startCloudLists()
        #expect(model.cloudListToOffer == nil, "no sheet during the onboarding")
        #expect(model.cloudListForOnboarding?.id == "old")

        // Shown on the last page, taken or not: that was the offer.
        model.markCloudListsOffered()
        model.preferences.hasCompletedOnboarding = true
        #expect(model.cloudListToOffer == nil)
        #expect(model.cloudListForOnboarding == nil)
    }

    @Test func noOfferBeforeOnboardingIsDone() {
        let cloud = InMemoryAppListCloud([Self.list("old", [.cask("maccy")])])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.preferences.hasCompletedOnboarding = false
        model.startCloudLists()
        #expect(model.cloudListToOffer == nil)
        model.preferences.hasCompletedOnboarding = true
        #expect(model.cloudListToOffer?.id == "old")
    }

    @Test func aListFromAnotherMacArrivesWhileRunning() async {
        let cloud = InMemoryAppListCloud()
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.startCloudLists()
        #expect(model.otherMacLists.isEmpty)
        cloud.receive(Self.list("new", [.cask("maccy")]))
        for _ in 0..<100 where model.otherMacLists.isEmpty { await Task.yield() }
        #expect(model.otherMacLists.map(\.id) == ["new"])
    }

    @Test func withoutICloudNothingHappens() {
        let model = HopperyModel.previewReplacing()
        #expect(!model.canKeepAppListsInICloud)
        model.startCloudLists()
        model.publishAppListToICloud()
        #expect(model.otherMacLists.isEmpty)
    }

    @Test func theMacsIDIsStableAndNotTheHardwareUUID() {
        #expect(MacIdentity.id == MacIdentity.id)
        #expect(MacIdentity.id.count == 16)
        #expect(MacIdentity.id.allSatisfy { $0.isHexDigit })
    }

    // MARK: Sources

    @Test func thisMacsEntryNamesEveryDeveloperSourceAndTheOthersAreOffered() throws {
        let other = MacAppList(id: "air", name: "MacBook Air", updatedAt: .now, list: AppList(
            taps: [AppList.Tap(name: "acme/apps", remote: "https://git.example.com/acme/homebrew-apps.git"),
                   AppList.Tap(name: "openai/tools"), AppList.Tap(name: "homebrew/cask-fonts")],
            entries: []
        ).text(header: []))
        let cloud = InMemoryAppListCloud([other])
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.tapCatalog = TapCatalog(taps: [
            HomebrewTap(name: "openai/tools", isTrusted: true),
            HomebrewTap(name: "homebrew/services", isOfficial: true, isTrusted: true),
        ])
        model.startCloudLists()

        // A source nothing is installed from is in this Mac's entry; Homebrew's own extra taps aren't.
        let mine = try #require(cloud.lists().first { $0.id == MacIdentity.id })
        #expect(mine.appList.taps.map(\.name) == ["openai/tools"])

        // The other Mac has no apps, so it isn't on the On Other Macs page, but its sources are offered: the one
        // this Mac doesn't have, with its own address, never Homebrew's own taps.
        #expect(model.otherMacLists.isEmpty)
        #expect(model.sourcesOnOtherMacs == [
            OtherMacSource(name: "acme/apps", remote: "https://git.example.com/acme/homebrew-apps.git", macName: "MacBook Air"),
        ])
        #expect(model.sourcesOnOtherMacs.first?.address == "https://git.example.com/acme/homebrew-apps.git")

        // Added here: no longer offered.
        model.tapCatalog = TapCatalog(taps: model.tapCatalog.taps + [HomebrewTap(name: "acme/apps", isTrusted: true)])
        #expect(model.sourcesOnOtherMacs.isEmpty)
    }

    @Test func aMacWithOnlyASourceKeepsAnEntry() {
        let cloud = InMemoryAppListCloud()
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.installed = [:]
        model.tapCatalog = TapCatalog(taps: [HomebrewTap(name: "acme/apps", isTrusted: true)])
        model.publishAppListToICloud()
        #expect(cloud.lists().first?.appList.taps.map(\.name) == ["acme/apps"])

        model.tapCatalog = .empty
        model.publishAppListToICloud()
        #expect(cloud.lists().isEmpty, "no apps and no sources: no entry")
    }

    // MARK: Settings

    @Test func aSettingChangedHereGoesToICloudAndALaterChangeElsewhereComesBack() throws {
        let cloud = InMemoryAppListCloud()
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.startCloudLists()
        #expect(cloud.settings() == nil, "a Mac whose settings are as Hoppery came writes nothing")

        model.setExpertMode(true)
        model.syncSettingsWithICloud()
        let saved = try #require(cloud.settings())
        #expect(saved.entries.keys.sorted() == ["expertMode"])
        #expect(saved.entries["expertMode"]?.value == .bool(true))

        // Another Mac: changed the sidebar later, and still has an old "expert mode off".
        var theirs = saved
        theirs.entries["pinnedCategories"] = .init(value: .strings(["design", "utilities"]), changedAt: .now.addingTimeInterval(5))
        theirs.entries["expertMode"] = .init(value: .bool(false), changedAt: .distantPast)
        cloud.saveSettings(theirs)
        model.syncSettingsWithICloud()
        #expect(model.preferences.pinnedCategories == [.design, .utilities])
        #expect(model.preferences.expertMode, "the later change wins, setting by setting")
        // This Mac's later value is back in iCloud, the other Mac's sidebar stays.
        let merged = try #require(cloud.settings())
        #expect(merged.entries["expertMode"]?.value == .bool(true))
        #expect(merged.entries["pinnedCategories"]?.value == .strings(["design", "utilities"]))

        // Taking a value over is not a change of this Mac's: nothing is written again.
        model.syncSettingsWithICloud()
        #expect(cloud.settings() == merged)
    }

    @Test func aNewMacTakesOverWhatICloudHas() async throws {
        let cloud = InMemoryAppListCloud()
        cloud.saveSettings(SyncedSettings(entries: [
            "expertMode": .init(value: .bool(true), changedAt: .now.addingTimeInterval(-3600)),
            "autoUpdateApps": .init(value: .bool(false), changedAt: .now.addingTimeInterval(-3600)),
            "updateFrequency": .init(value: .string("weekly"), changedAt: .now.addingTimeInterval(-3600)),
            "autoUpdateExclusions": .init(value: .strings(["cask:firefox"]), changedAt: .now.addingTimeInterval(-3600)),
            // Not this version's, or not of the setting's kind: left alone, and kept in iCloud.
            "somethingNewer": .init(value: .bool(true), changedAt: .now),
            "removeDataByDefault": .init(value: .string("yes"), changedAt: .now),
        ]))
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.startCloudLists()

        #expect(model.preferences.expertMode && model.preferences.showCommandLineTools)
        #expect(!model.preferences.autoUpdateApps)
        #expect(model.preferences.updateFrequency == .weekly)
        #expect(model.preferences.autoUpdateExclusions == [.cask("firefox")])
        #expect(!model.preferences.removeDataByDefault)
        // The store is rebuilt, as when the mode is switched here: command line tools show now.
        #expect(model.snapshotTask != nil)
        #expect(cloud.settings()?.entries["somethingNewer"] != nil)

        // Another Mac changes one while Hoppery runs here: it arrives by itself.
        var theirs = try #require(cloud.settings())
        theirs.entries["expertMode"] = .init(value: .bool(false), changedAt: .now.addingTimeInterval(1))
        cloud.receive(theirs)
        for _ in 0..<200 where model.preferences.expertMode { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.preferences.expertMode)
    }

    @Test func turnedOffNothingIsSharedEitherWay() {
        let cloud = InMemoryAppListCloud()
        cloud.saveSettings(SyncedSettings(entries: ["expertMode": .init(value: .bool(true), changedAt: .now)]))
        let model = HopperyModel.previewReplacing(appListCloud: cloud)
        model.preferences.keepsSettingsInICloud = false
        model.startCloudLists()
        #expect(!model.preferences.expertMode)
        model.preferences.autoCleanup = false
        model.syncSettingsWithICloud()
        #expect(cloud.settings()?.entries.keys.sorted() == ["expertMode"])

        // Turned on: iCloud's later values come, this Mac's own changes go.
        model.setKeepsSettingsInICloud(true)
        #expect(model.preferences.expertMode)
        #expect(cloud.settings()?.entries["autoCleanup"]?.value == .bool(false))
    }

    @Test func aSettingChangedHereStaysChangedAfterARelaunch() {
        let defaults = VolatileDefaults()
        Preferences(defaults: defaults).expertMode = true
        #expect(Preferences(defaults: defaults).sharedSettings().entries.keys.sorted() == ["expertMode"])
        // A new Mac has nothing to say.
        #expect(Preferences.inMemory().sharedSettings().entries.isEmpty)
    }

    @Test func oneUnreadableSettingDoesntLoseTheRest() throws {
        let json = #"{"entries":{"expertMode":{"value":true,"changedAt":"2026-11-10T01:00:00Z"},"broken":{"value":{"a":1},"changedAt":"2026-11-10T01:00:00Z"},"undated":{"value":true}}}"#
        let settings = try JSONDecoder.brew.decode(SyncedSettings.self, from: Data(json.utf8))
        #expect(settings.entries.keys.sorted() == ["expertMode"])
        let again = try JSONDecoder.brew.decode(SyncedSettings.self, from: JSONEncoder.brew.encode(settings))
        #expect(again == settings)
    }
}
