//
//  HopperyModel+CloudLists.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// The user's Macs in iCloud: every Mac with Hoppery keeps its list of apps and its developers' sources there
/// (`MacAppList`, `AppListCloud`), and the others offer to install what they don't have yet. The settings the Macs
/// share are there too, one entry for all of them (`SyncedSettings`, "Settings" below).
///
/// - This Mac's list is written after every refresh of the installed apps, when it changed (and at launch, when another
///   Mac removed it). A Mac without apps from Hoppery has no list there.
/// - The other Macs' lists are read at launch and whenever iCloud brings a change.
/// - On a Mac that hasn't got the apps yet, the most recently changed list that has some it could install is offered
///   once: on the onboarding's last page (`cloudListForOnboarding`), or, when iCloud brings the list only later, in
///   the list's sheet (`cloudListToOffer`). After that Hoppery never offers one by itself again on this Mac, also
///   not for a Mac that shows up later. My Apps → On Other Macs has every list.
extension HopperyModel {
    /// This copy of Hoppery can keep lists in iCloud (Release builds signed with the iCloud entitlement).
    public var canKeepAppListsInICloud: Bool { services.appListCloud.isAvailable }

    /// The sidebar lists "On Other Macs" exactly while another Mac's list with apps is in iCloud; with the last list
    /// removed (`removeAppListFromICloud`), the row goes.
    public var showsOtherMacs: Bool { !otherMacLists.isEmpty }

    /// Someone is signed in to iCloud on this Mac.
    public var isSignedInToICloud: Bool { services.appListCloud.isSignedIn }

    func reloadCloudLists() {
        let ownID = MacIdentity.id
        let others = services.appListCloud.lists()
            .filter { $0.id != ownID }
            .sorted { $0.updatedAt > $1.updatedAt }
        if others != otherMacEntries { otherMacEntries = others }
        let withApps = others.filter { !$0.appList.entries.isEmpty }
        if withApps != otherMacLists { otherMacLists = withApps }
    }

    /// Settings → General: turned off, this Mac's list leaves iCloud; turned on, it's written again.
    public func setKeepsAppListInICloud(_ keeps: Bool) {
        preferences.keepsAppListInICloud = keeps
        if keeps {
            publishAppListToICloud()
        } else {
            services.appListCloud.remove(id: MacIdentity.id)
        }
    }

    /// Uninstall Hoppery: this Mac's list goes, and nothing writes it again. The shared settings stay: the other
    /// Macs use them.
    func forgetThisMacInICloud() {
        cloudListsTask?.cancel()
        cloudListsTask = nil
        settingsSyncTask?.cancel()
        settingsSyncTask = nil
        preferences.onSharedSettingChange = nil
        services.appListCloud.remove(id: MacIdentity.id)
    }

    // MARK: Sources of the other Macs

    /// The developers' sources the user's other Macs have and this one doesn't, by name, each with the Mac whose
    /// entry changed last. Settings → Sources offers to add them (the usual question, nothing is added unasked: a
    /// source is somebody's code).
    public var sourcesOnOtherMacs: [OtherMacSource] {
        var seen: Set<String> = []
        var sources: [OtherMacSource] = []
        for mac in otherMacEntries {
            for tap in mac.appList.taps {
                let name = tap.name.lowercased()
                guard !TapName.isOfficial(name), tapCatalog.tap(named: name) == nil,
                      seen.insert(name).inserted else { continue }
                sources.append(OtherMacSource(name: name, remote: tap.remote, macName: mac.name))
            }
        }
        return sources.sorted { $0.name < $1.name }
    }

    // MARK: Settings

    /// The settings the user's Macs share (`SharedSetting`): what iCloud has that changed later comes to this
    /// Mac, then what this Mac changed later goes to iCloud. Setting by setting, the last change wins. Runs at
    /// launch, whenever iCloud brings a change and a moment after the user changed one here.
    func syncSettingsWithICloud() {
        let cloud = services.appListCloud
        guard cloud.isAvailable, preferences.keepsSettingsInICloud else { return }
        let stored = cloud.settings()
        if let stored { takeOverSharedSettings(stored) }
        let merged = preferences.sharedSettings().merging(stored)
        if merged != stored, !merged.entries.isEmpty { cloud.saveSettings(merged) }
    }

    private func takeOverSharedSettings(_ settings: SyncedSettings) {
        let changed = preferences.takeOver(settings)
        guard !changed.isEmpty else { return }
        // What a change of these does when it is made on this Mac (`setExpertMode`, Settings → Updates).
        if changed.contains(.expertMode) { rebuildSnapshot() }
        let registration: Set<SharedSetting> = [.expertMode, .autoUpdateApps, .autoUpdateHomebrew, .autoUpdateZerobrew]
        if !changed.isDisjoint(with: registration) {
            Task { [weak self] in await self?.syncBackgroundItems() }
        }
    }

    /// A shared setting changed on this Mac: written to iCloud a moment later, so a run of changes is one write.
    func scheduleSettingsSync() {
        settingsSyncTask?.cancel()
        settingsSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.syncSettingsWithICloud()
        }
    }

    /// Settings → General: turned on, this Mac takes over what iCloud has and adds its own; turned off, it keeps its
    /// settings to itself (what is in iCloud stays for the other Macs).
    public func setKeepsSettingsInICloud(_ keeps: Bool) {
        preferences.keepsSettingsInICloud = keeps
        if keeps { syncSettingsWithICloud() }
    }

    // MARK: Offering a list

    /// How many apps of `mac`'s list this Mac could install now (not here yet, and a source here offers them).
    public func installableCount(from mac: MacAppList) -> Int {
        appListPlan(mac.appList).count { $0.status.isSelectable }
    }

    /// The list the onboarding's last page offers (`SetupStep`), so a new Mac is asked as part of setting up.
    public var cloudListForOnboarding: MacAppList? { offerableCloudList }

    /// A list was offered: Hoppery never offers one by itself again on this Mac, also not another Mac's.
    public func markCloudListsOffered() {
        preferences.hasOfferedCloudList = true
    }
}
