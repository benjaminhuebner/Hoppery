//
//  Preferences.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.07.26.
//

import Foundation
import Observation

public enum UpdateFrequency: String, Codable, Sendable, CaseIterable, Identifiable {
    case hourly, every6Hours, daily, weekly
    public var id: String { rawValue }
    public var interval: TimeInterval {
        switch self {
        case .hourly: 3600
        case .every6Hours: 6 * 3600
        case .daily: 24 * 3600
        case .weekly: 7 * 24 * 3600
        }
    }
    public var title: String {
        switch self {
        case .hourly: "Every Hour"
        case .every6Hours: "Every 6 Hours"
        case .daily: "Daily"
        case .weekly: "Weekly"
        }
    }
}

/// User settings, persisted in UserDefaults. Observable so views can bind with `@Bindable`.
@MainActor
@Observable
public final class Preferences {
    private let defaults: UserDefaults

    public var hasCompletedOnboarding: Bool { didSet { save(hasCompletedOnboarding, .hasCompletedOnboarding) } }
    /// The page a first run of the onboarding is on (the page's number in the onboarding's own order), nil before it
    /// started and once it is done. Hoppery can be quit in the middle: after App Management is turned on, macOS
    /// offers "Quit & Reopen". The next launch carries on at this page instead of starting over.
    public var onboardingResumeStep: Int? { didSet { save(onboardingResumeStep, .onboardingResumeStep) } }
    /// The pages of that run, in order (a permission that was in place when it began has no page).
    public var onboardingResumePlan: [Int] { didSet { save(onboardingResumePlan, .onboardingResumePlan) } }
    /// The store has command line tools (formulae, and casks without an app) exactly in expert mode; there is no
    /// switch of its own.
    public var showCommandLineTools: Bool { expertMode }
    /// Expert mode: formulae beside the casks, Homebrew's own words for both (`KindNoun`), the exact commands and
    /// the console instead of progress only.
    public var expertMode: Bool { didSet { save(expertMode, .expertMode); noteChange(.expertMode, expertMode != oldValue) } }
    public var autoUpdateApps: Bool {
        didSet { save(autoUpdateApps, .autoUpdateApps); noteChange(.autoUpdateApps, autoUpdateApps != oldValue) }
    }
    /// Expert mode, the Homebrew page: keep Homebrew itself up to date. Outside expert mode it always is.
    public var autoUpdateHomebrew: Bool {
        didSet { save(autoUpdateHomebrew, .autoUpdateHomebrew); noteChange(.autoUpdateHomebrew, autoUpdateHomebrew != oldValue) }
    }
    /// Expert mode, the Homebrew page: keep zerobrew itself up to date. Outside expert mode it always is.
    public var autoUpdateZerobrew: Bool {
        didSet { save(autoUpdateZerobrew, .autoUpdateZerobrew); noteChange(.autoUpdateZerobrew, autoUpdateZerobrew != oldValue) }
    }
    /// Expert mode, the Homebrew page: `brew cleanup` / `zb gc` weekly and after updates. Outside expert mode it runs.
    public var autoCleanup: Bool { didSet { save(autoCleanup, .autoCleanup); noteChange(.autoCleanup, autoCleanup != oldValue) } }
    /// Expert mode, the Homebrew page: `brew doctor` once a day. Outside expert mode it runs.
    public var dailyHealthCheck: Bool {
        didSet { save(dailyHealthCheck, .dailyHealthCheck); noteChange(.dailyHealthCheck, dailyHealthCheck != oldValue) }
    }
    /// Apps that are never updated automatically.
    public var autoUpdateExclusions: Set<AppID> {
        didSet {
            save(autoUpdateExclusions.map(\.rawValue).sorted(), .autoUpdateExclusions)
            noteChange(.autoUpdateExclusions, autoUpdateExclusions != oldValue)
        }
    }
    /// How Hoppery gets administrator rights. The helper by default: no password prompts once it's allowed.
    public var adminAccess: AdminAccess { didSet { save(adminAccess.rawValue, .adminAccess) } }
    /// Default state of "Remove app data" in the uninstall sheet.
    public var removeDataByDefault: Bool {
        didSet { save(removeDataByDefault, .removeDataByDefault); noteChange(.removeDataByDefault, removeDataByDefault != oldValue) }
    }
    /// Where the Hoppery API lives. Not a setting in the app: the build decides it (`HopperyAPI.defaultBaseURL`),
    /// and `defaults write … Hoppery.apiBaseURL` overrides it for development.
    public let apiBaseURL: URL
    public var lastUpdateCheck: Date? { didSet { save(lastUpdateCheck, .lastUpdateCheck) } }
    public var lastHomebrewUpdate: Date? { didSet { save(lastHomebrewUpdate, .lastHomebrewUpdate) } }
    public var lastZerobrewUpdate: Date? { didSet { save(lastZerobrewUpdate, .lastZerobrewUpdate) } }
    /// The apps' categories shown in the sidebar, in order.
    public var pinnedCategories: [AppCategory] {
        didSet {
            save(pinnedCategories.map(\.rawValue), .pinnedCategories)
            noteChange(.pinnedCategories, pinnedCategories != oldValue)
        }
    }
    /// This Mac keeps its list of apps in iCloud for the user's other Macs (`HopperyModel.publishAppListToICloud`).
    public var keepsAppListInICloud: Bool { didSet { save(keepsAppListInICloud, .keepsAppListInICloud) } }
    /// The settings named by `SharedSetting` are the same on all of the user's Macs, through their iCloud
    /// (`HopperyModel.syncSettingsWithICloud`).
    public var keepsSettingsInICloud: Bool { didSet { save(keepsSettingsInICloud, .keepsSettingsInICloud) } }
    /// When each shared setting last changed on this Mac, or was taken over from iCloud with the date it changed on
    /// another Mac (the setting's name → date). A setting never changed here has no date, so iCloud's value wins.
    private var sharedSettingDates: [String: Date] { didSet { save(sharedSettingDates, .sharedSettingDates) } }
    /// Called when the user changed a shared setting on this Mac (not when iCloud's value was taken over).
    @ObservationIgnored public var onSharedSettingChange: (@MainActor () -> Void)?
    @ObservationIgnored private var isTakingOverSharedSettings = false
    /// Hoppery offered once to install the apps of another of the user's Macs (on the onboarding's last page, or
    /// in a sheet when iCloud brought the list later). It never offers again on this Mac, also not for a Mac that
    /// shows up later; My Apps → On Other Macs has every list at any time.
    public var hasOfferedCloudList: Bool { didSet { save(hasOfferedCloudList, .hasOfferedCloudList) } }
    /// macOS already asked whether Hoppery may read other apps' data (`AppDataAccessProbe`); from then on Hoppery
    /// checks without making it ask.
    public var hasAskedForAppData: Bool { didSet { save(hasAskedForAppData, .hasAskedForAppData) } }
    /// Hoppery's own source (`TapReference.hoppery`) was added on this Mac, or the user removed it here. From
    /// then on it is theirs like any other source: Hoppery never adds it again, so one they removed stays removed
    /// (`HopperyModel.addHopperyTapIfNeeded`). It belongs to this Mac like its sources: not shared through
    /// iCloud, and not part of `resetToDefaults()`.
    public var hasAddedHopperyTap: Bool { didSet { save(hasAddedHopperyTap, .hasAddedHopperyTap) } }

    /// The sidebar's categories on a new install.
    public static let defaultPinnedCategories: [AppCategory] = [
        .productivity, .developerTools, .utilities, .design, .photoVideo, .communication,
    ]

    private enum Key: String {
        case hasCompletedOnboarding, expertMode, autoUpdateApps,
             updateFrequency, includeSelfUpdatingApps, autoUpdateExclusions, removeDataByDefault, apiBaseURL,
             lastUpdateCheck, pinnedCategories, adminAccess, keepsAppListInICloud, hasOfferedCloudList,
             hasAskedForAppData, autoUpdateHomebrew, autoUpdateZerobrew, autoCleanup, dailyHealthCheck,
             lastHomebrewUpdate, lastZerobrewUpdate, onboardingResumeStep, onboardingResumePlan,
             keepsSettingsInICloud, sharedSettingDates, pinnedFormulaCategories, hasAddedHopperyTap
        var name: String { "Hoppery.\(rawValue)" }
    }

    /// The values of a new install that `resetToDefaults()` restores.
    private enum Default {
        static let expertMode = false
        static let autoUpdateApps = true
        static let autoUpdateManagers = true
        static let autoCleanup = true
        static let dailyHealthCheck = true
        static let updateFrequency = UpdateFrequency.every6Hours
        static let includeSelfUpdatingApps = true
        static let removeDataByDefault = false
        static let adminAccess = AdminAccess.helper
        static let keepsAppListInICloud = true
        static let keepsSettingsInICloud = true
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: Key, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key.name) == nil ? fallback : defaults.bool(forKey: key.name)
        }
        hasCompletedOnboarding = bool(.hasCompletedOnboarding, false)
        onboardingResumeStep = defaults.object(forKey: Key.onboardingResumeStep.name) as? Int
        onboardingResumePlan = (defaults.object(forKey: Key.onboardingResumePlan.name) as? [Int]) ?? []
        expertMode = bool(.expertMode, Default.expertMode)
        autoUpdateApps = bool(.autoUpdateApps, Default.autoUpdateApps)
        autoUpdateHomebrew = bool(.autoUpdateHomebrew, Default.autoUpdateManagers)
        autoUpdateZerobrew = bool(.autoUpdateZerobrew, Default.autoUpdateManagers)
        autoCleanup = bool(.autoCleanup, Default.autoCleanup)
        dailyHealthCheck = bool(.dailyHealthCheck, Default.dailyHealthCheck)
        updateFrequency = defaults.string(forKey: Key.updateFrequency.name).flatMap(UpdateFrequency.init)
            ?? Default.updateFrequency
        includeSelfUpdatingApps = bool(.includeSelfUpdatingApps, Default.includeSelfUpdatingApps)
        autoUpdateExclusions = Set((defaults.stringArray(forKey: Key.autoUpdateExclusions.name) ?? []).map(AppID.init))
        removeDataByDefault = bool(.removeDataByDefault, Default.removeDataByDefault)
        adminAccess = defaults.string(forKey: Key.adminAccess.name).flatMap(AdminAccess.init) ?? Default.adminAccess
        apiBaseURL = defaults.string(forKey: Key.apiBaseURL.name).flatMap(URL.init(string:)) ?? HopperyAPI.defaultBaseURL
        lastUpdateCheck = defaults.object(forKey: Key.lastUpdateCheck.name) as? Date
        lastHomebrewUpdate = defaults.object(forKey: Key.lastHomebrewUpdate.name) as? Date
        lastZerobrewUpdate = defaults.object(forKey: Key.lastZerobrewUpdate.name) as? Date
        pinnedCategories = defaults.stringArray(forKey: Key.pinnedCategories.name).map { $0.map(AppCategory.init) }
            ?? Self.defaultPinnedCategories
        pinnedFormulaCategories = (defaults.stringArray(forKey: Key.pinnedFormulaCategories.name) ?? []).map(AppCategory.init)
        keepsAppListInICloud = bool(.keepsAppListInICloud, Default.keepsAppListInICloud)
        hasOfferedCloudList = bool(.hasOfferedCloudList, false)
        hasAskedForAppData = bool(.hasAskedForAppData, false)
        hasAddedHopperyTap = bool(.hasAddedHopperyTap, false)
        keepsSettingsInICloud = bool(.keepsSettingsInICloud, Default.keepsSettingsInICloud)
        sharedSettingDates = (defaults.object(forKey: Key.sharedSettingDates.name) as? [String: Date]) ?? [:]
    }

    /// Where the sidebar's categories of one side of the store are kept: the apps' or the formulae's.
    public static func pinnedCategoriesKeyPath(for kind: PackageKind) -> ReferenceWritableKeyPath<Preferences, [AppCategory]> {
        switch kind {
        case .cask: \.pinnedCategories
        case .formula: \.pinnedFormulaCategories
        }
    }

    /// Shows the category of that side in the sidebar (after the ones already there) or takes it out.
    public func setPinned(_ category: AppCategory, _ pinned: Bool, kind: PackageKind = .cask) {
        let pinnedOfKind = Self.pinnedCategoriesKeyPath(for: kind)
        if pinned {
            guard !self[keyPath: pinnedOfKind].contains(category) else { return }
            self[keyPath: pinnedOfKind].append(category)
        } else {
            self[keyPath: pinnedOfKind].removeAll { $0 == category }
        }
    }

    /// Whether Hoppery keeps the package manager itself up to date: always outside expert mode; in expert mode as
    /// its switch on the Homebrew page says.
    public func updatesAutomatically(_ kind: SourceKind) -> Bool {
        guard expertMode else { return true }
        return kind == .zerobrew ? autoUpdateZerobrew : autoUpdateHomebrew
    }

    /// When this package manager was last updated.
    public func lastUpdate(of kind: SourceKind) -> Date? {
        kind == .zerobrew ? lastZerobrewUpdate : lastHomebrewUpdate
    }

    /// Weekly cleanup and cleanup after updates: always outside expert mode.
    public var cleansUpAutomatically: Bool { !expertMode || autoCleanup }

    /// The daily `brew doctor`: always outside expert mode.
    public var checksHealthDaily: Bool { !expertMode || dailyHealthCheck }

    func isAutoUpdateEnabled(for id: AppID) -> Bool {
        autoUpdateApps && !autoUpdateExclusions.contains(id)
    }

    private func noteChange(_ setting: SharedSetting, _ changed: Bool) {
        guard changed, !isTakingOverSharedSettings else { return }
        sharedSettingDates[setting.rawValue] = .now
        onSharedSettingChange?()
    }

    private func sharedValue(_ setting: SharedSetting) -> SyncedSettings.Value {
        switch setting {
        case .expertMode: .bool(expertMode)
        case .autoUpdateApps: .bool(autoUpdateApps)
        case .autoUpdateHomebrew: .bool(autoUpdateHomebrew)
        case .autoUpdateZerobrew: .bool(autoUpdateZerobrew)
        case .autoCleanup: .bool(autoCleanup)
        case .dailyHealthCheck: .bool(dailyHealthCheck)
        case .updateFrequency: .string(updateFrequency.rawValue)
        case .includeSelfUpdatingApps: .bool(includeSelfUpdatingApps)
        case .autoUpdateExclusions: .strings(autoUpdateExclusions.map(\.rawValue).sorted())
        case .removeDataByDefault: .bool(removeDataByDefault)
        case .pinnedCategories: .strings(pinnedCategories.map(\.rawValue))
        case .pinnedFormulaCategories: .strings(pinnedFormulaCategories.map(\.rawValue))
        }
    }
}
