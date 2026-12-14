//
//  HopperyModel.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.07.26.
//

import Foundation
import Observation

/// The app's single source of truth: sources, catalog, installed apps, updates and the operation queue (one serial
/// lane per package manager). Views use `@EnvironmentModel`: `@Environment(HopperyModel.self)` traps without a model.
@MainActor
@Observable
public final class HopperyModel {
    public let services: BrewServices
    public let preferences: Preferences
    /// Settings → Advanced → Storage and the Updates page's notice (`HopperyModel+Housekeeping`).
    public let housekeeping: Housekeeping
    /// The uninstall sheet's steps and progress (`HopperyModel+SelfUninstall`).
    public let selfUninstall: SelfUninstall
    /// Updates of Hoppery itself, set by the app; nil where nothing updates it (HopperyAgent, tests).
    public var selfUpdater: (any SelfUpdater)?

    /// Sources in priority order. Index 0 wins when several sources offer the same app.
    public internal(set) var sources: [PackageSource]
    public internal(set) var managerStatus: [SourceKind: BackendStatus] = [.zerobrew: .unknown, .homebrew: .unknown]
    /// Newer versions of the package managers themselves, found by the last update check. Only these get an
    /// Update button: `brew update` or `zb update` on a current manager changes nothing the user can see.
    public internal(set) var managerUpdates: [SourceKind: String] = [:]
    public internal(set) var snapshot: CatalogSnapshot = .empty {
        didSet {
            artifactIndex = Self.artifactIndex(for: snapshot.apps.values)
            popularityOrder = snapshot.apps.values
                .sorted { ($0.installs30d ?? 0) > ($1.installs30d ?? 0) }
                .map(\.id)
            setInstalled(canonicalized(installed, appID: \.appID))
            setUpdates(canonicalized(updates, appID: \.appID))
            snapshotRevision &+= 1
        }
    }
    public internal(set) var catalogPhase: LoadPhase = .idle
    public internal(set) var installed: [AppID: InstalledPackage] = [:] { didSet { installedRevision &+= 1 } }
    public internal(set) var updates: [AppID: PendingUpdate] = [:] { didSet { updatesRevision &+= 1 } }
    /// Apps found in /Applications that match a cask but aren't managed by any source.
    public internal(set) var externallyInstalled: [AppID: URL] = [:]
    public internal(set) var operations: [BrewOperation] = []
    /// Unfinished operations, and the one per app. Maintained on start/finish so views don't scan `operations`.
    public internal(set) var activeOperations: [BrewOperation] = []
    var activeByApp: [AppID: BrewOperation] = [:]
    /// Apps whose bundle was found on disk (refreshed off the main actor). Drives Open vs. Installed.
    var openableApps: Set<AppID> = [] { didSet { openableRevision &+= 1 } }
    /// `openableApps` was worked out at least once since launch: before that, a missing app bundle means nothing.
    public internal(set) var hasFoundAppBundles = false { didSet { openableRevision &+= 1 } }
    public internal(set) var isCheckingForUpdates = false
    /// Why the last update check couldn't query every source (e.g. "Homebrew: …"), or nil when it could.
    /// Updates from those sources are kept from the check before.
    public internal(set) var lastUpdateCheckFailure: String?
    /// The user asked to see onboarding again; the app shows it while this is true.
    public internal(set) var isOnboardingRequested = false
    /// A page another window asked the main window to show (Settings → Sources → Show Apps). The main window shows it
    /// and takes it (`takePageRequest()`).
    public internal(set) var pageRequest: StoreRoute?
    /// True while the catalog is being rebuilt (e.g. after expert mode was turned on).
    public internal(set) var isRefreshingCatalog = false
    public internal(set) var isRefreshingInstalled = false
    public internal(set) var hasLoadedInstalled = false
    /// The lists of the user's other Macs in iCloud, most recently changed first (`HopperyModel+CloudLists`).
    public internal(set) var otherMacLists: [MacAppList] = []
    /// Every other Mac's entry in iCloud, also one without apps (it may have sources), most recently changed first.
    var otherMacEntries: [MacAppList] = []
    /// The transient, user-facing message, shown as a toast at the top of the window (`.brewBanner()`).
    public var bannerMessage: BannerMessage?
    /// A manager that can't run until the user resolves something, while they are being asked (the app shows
    /// a sheet for it). See "Blocked managers" in HopperyModel+Blockers.swift.
    public internal(set) var blockerRequest: BlockerRequest?
    /// True while the answer runs (macOS's administrator prompt is up).
    public internal(set) var isResolvingBlocker = false
    /// A third-party tap Homebrew won't use until it is trusted, while the user is asked whether to trust it (the
    /// app shows a sheet for it). See "Taps nobody reviewed" in HopperyModel+Blockers.swift.
    public internal(set) var trustRequest: TapTrustRequest?
    /// True while `brew trust` runs for `trustRequest`.
    public internal(set) var isTrustingTap = false
    /// The third-party taps on this Mac and what they offer (HopperyModel+Taps). Kept from the last read.
    public internal(set) var tapCatalog: TapCatalog = .empty
    /// The updater and the helper as macOS reports them (`refreshBackgroundItems`).
    public internal(set) var backgroundItems: [BackgroundItem: BackgroundItemStatus] = [:]
    /// Whether the helper keeps a password for this account; nil while the helper doesn't answer.
    public internal(set) var helperHasPassword: Bool?
    /// Apps HopperyAgent updated while Hoppery was closed, newest first (the last 7 days).
    public internal(set) var backgroundUpdates: [BackgroundUpdateRecord] = []
    /// The command typed into the console that runs right now (expert mode, `HopperyModel+Console`).
    public internal(set) var consoleCommand: ConsoleCommand?
    /// Whether Hoppery may update and remove other apps (System Settings → Privacy & Security → App Management),
    /// as last checked (`HopperyModel+AppManagement`).
    public internal(set) var appManagement: AppManagementStatus = .unknown
    /// Whether Hoppery may read other apps' data for a clean removal, as last checked (`HopperyModel+AppManagement`).
    public internal(set) var appDataAccess: AppDataAccessStatus = .unknown

    // Memoized lists (`pendingUpdates`, `installedApps`), keyed by revisions of their inputs.
    /// Catalog queries that walk thousands of apps, kept per catalog version (`derived(_:_:)`).
    @ObservationIgnored var derivedCache = DerivedCache()
    @ObservationIgnored private var installedRevision = 0
    @ObservationIgnored private var updatesRevision = 0
    @ObservationIgnored private var openableRevision = 0
    @ObservationIgnored private(set) var snapshotRevision = 0
    @ObservationIgnored private var pendingCache: (key: [Int], value: [PendingUpdate])?
    @ObservationIgnored private var installedAppsCache: (key: [Int], value: [CatalogApp])?

    // The state below belongs to the extensions in the other HopperyModel+… files.

    // Lifecycle
    /// Startup runs in its own task, so a cancelled caller (the window's `.task` when the window closes) can't cancel it.
    @ObservationIgnored var startupTask: Task<Void, Never>?
    /// Wake and activation triggers are ignored until startup finished (startup runs maintenance itself when due).
    @ObservationIgnored var hasFinishedStartup = false
    /// The running maintenance pass. Wake, activation and the scheduler wait for it instead of starting another.
    @ObservationIgnored var maintenanceTask: Task<Void, Never>?
    @ObservationIgnored var backgroundTask: Task<Void, Never>?
    /// Follows the lists in iCloud while Hoppery runs (`startCloudLists`).
    @ObservationIgnored var cloudListsTask: Task<Void, Never>?
    /// Writes a changed shared setting to iCloud a moment after the last change (`scheduleSettingsSync`).
    @ObservationIgnored var settingsSyncTask: Task<Void, Never>?

    // Catalog and discovery
    @ObservationIgnored var snapshotTask: Task<Void, Never>?
    @ObservationIgnored var artifactIndex: [String: AppID] = [:]
    /// App ids sorted by 30-day installs (descending), rebuilt with each snapshot.
    @ObservationIgnored var popularityOrder: [AppID] = []
    // Overlapping refreshes: a result only commits when no refresh that started later has committed already.
    @ObservationIgnored var catalogRefreshStarted = 0
    @ObservationIgnored var catalogRefreshCommitted = 0

    // Installed apps and updates
    @ObservationIgnored var openURLs: [AppID: URL] = [:]
    /// The running update check. Callers that arrive meanwhile ask it to run once more and wait for it.
    @ObservationIgnored var updateCheckTask: Task<Void, Never>?
    @ObservationIgnored var needsRecheck = false
    @ObservationIgnored var recheckRefreshesInstalled = false
    /// Apps installed, updated or removed while the current update check ran; its results for them are older.
    @ObservationIgnored var changedDuringCheck: Set<AppID> = []
    // Overlapping refreshes, as for the catalog.
    @ObservationIgnored var installedRefreshStarted = 0
    @ObservationIgnored var installedRefreshCommitted = 0
    /// When the installed apps were last read (`refreshInstalledAfterActivation`).
    @ObservationIgnored var installedRefreshedAt: Date?
    @ObservationIgnored var installedRefreshesRunning = 0

    // Operations
    /// The last operation queued in each lane; the next one waits for it.
    @ObservationIgnored var laneTails: [Lane: Task<Void, Never>] = [:]
    /// Whether an app with this bundle id or bundle path runs now (`automaticUpdateCandidates`).
    @ObservationIgnored var isAppRunning: @MainActor (_ bundleIdentifier: String?, _ path: String?) -> Bool
        = HopperyModel.isRunningOnThisMac

    // Blocked managers
    /// What the user started while a manager was blocked. Runs once the blocker is gone.
    @ObservationIgnored var blockedActions: [@MainActor () -> Void] = []
    /// The unprompted question about a blocker is asked once per launch.
    @ObservationIgnored var hasOfferedBlocker = false
    /// What runs again once the tap of `trustRequest` is trusted: what the user had started.
    @ObservationIgnored var trustActions: [@MainActor () -> Void] = []
    /// Failed operations already looked at for a refused tap, so each asks at most once.
    @ObservationIgnored var trustCheckedOperations: Set<UUID> = []

    // Console
    @ObservationIgnored var consoleTask: Task<Void, Never>?

    // Sources
    let persistence: SourcesPersistence?
    let tapStore: TapCatalogStore?
    /// The running read of the taps; callers that arrive meanwhile ask it to read once more and wait for it.
    @ObservationIgnored var tapRefreshTask: Task<Void, Never>?
    @ObservationIgnored var needsTapRefresh = false
    /// This launch's one attempt to add Hoppery's own source (`addHopperyTapIfNeeded`), running or done.
    @ObservationIgnored var hopperyTapTask: Task<Void, Never>?

    /// - Parameter persistsSources: keep the sources and the taps in Application Support (false: previews and tests).
    public init(services: BrewServices, preferences: Preferences, persistsSources: Bool = true) {
        self.services = services
        self.preferences = preferences
        self.housekeeping = Housekeeping()
        self.selfUninstall = SelfUninstall()
        let persistence = persistsSources ? SourcesPersistence() : nil
        self.persistence = persistence
        let tapStore = persistsSources ? TapCatalogStore() : nil
        self.tapStore = tapStore
        self.tapCatalog = tapStore?.load() ?? .empty
        self.sources = persistence?.loadSources() ?? PackageSource.defaults
    }

    // MARK: - Lookup

    public func app(_ id: AppID) -> CatalogApp? {
        if let app = snapshot.app(id) {
            // A tap package Homebrew doesn't describe yet is listed by its name only; once it is installed, its own
            // app and version say more.
            if app.version == nil, let pkg = installed[id], id.tap != nil {
                return placeholderApp(for: pkg, offers: app.offers)
            }
            return app
        }
        // Installed packages that aren't in the catalog (third-party taps) still get a page.
        if let pkg = installed[id] { return placeholderApp(for: pkg) }
        return nil
    }

    /// Whether the app should appear in store listings with the current settings. Hoppery's own cask never does:
    /// the store doesn't offer the app it runs in.
    public func isVisible(_ app: CatalogApp) -> Bool {
        !app.offers.isEmpty && (preferences.showCommandLineTools || !app.isCommandLine) && !app.isHoppery
    }

    public func apps(_ ids: [AppID]) -> [CatalogApp] {
        ids.compactMap { app($0) }.filter(isVisible)
    }

    /// The offer that will be used for a new install: the first enabled source whose manager is available.
    public func effectiveOffer(for app: CatalogApp) -> SourceOffer? {
        app.offers.first { offer in
            guard let source = sources.first(where: { $0.id == offer.sourceID }), source.isEnabled else { return false }
            return managerStatus[offer.sourceKind]?.isInstalled == true && services.backends[offer.sourceKind] != nil
        }
    }

    /// If the app can't be installed because a package manager is missing, which one.
    public func missingManager(for app: CatalogApp) -> SourceKind? {
        guard effectiveOffer(for: app) == nil else { return nil }
        return app.offers.first?.sourceKind
    }

    public func source(_ id: SourceID) -> PackageSource? { sources.first { $0.id == id } }

    public func sourceName(of id: SourceID) -> String {
        source(id)?.name ?? sourceKind(of: id).displayName
    }

    public func sourceKind(of id: SourceID) -> SourceKind {
        id == .zerobrew ? .zerobrew : .homebrew
    }

    // MARK: - Install state

    public func activeOperation(for id: AppID) -> BrewOperation? {
        guard let op = activeByApp[id], !op.isFinished else { return nil }
        return op
    }

    /// The latest operation on a package manager itself, running or finished: `.bootstrap` installs it,
    /// `.maintenance` updates it. With `kind`, the latest of that kind only.
    public func latestManagerOperation(_ kind: OperationKind? = nil, for manager: SourceKind) -> BrewOperation? {
        operations.last { op in
            guard op.sourceID == manager.sourceID else { return false }
            return kind.map { op.kind == $0 } ?? (op.kind == .bootstrap || op.kind == .maintenance)
        }
    }

    public func activeManagerOperation(_ kind: OperationKind, for manager: SourceKind) -> BrewOperation? {
        latestManagerOperation(kind, for: manager).flatMap { $0.isFinished ? nil : $0 }
    }

    /// The latest install of a package manager, when that is the last thing done with it.
    public func latestManagerInstall(for manager: SourceKind) -> BrewOperation? {
        latestManagerOperation(for: manager).flatMap { $0.kind == .bootstrap ? $0 : nil }
    }

    public func installState(for id: AppID) -> InstallState {
        if let op = activeOperation(for: id) {
            return op.state == .queued ? .queued(op.kind) : .working(op.kind, progress: op.progress)
        }
        // An app moved to the Trash by hand isn't installed for the user, whatever Homebrew still lists
        // (`isAppMissing`): it says Get again, and `install(_:)` puts it back from where it came.
        if let pkg = installed[id], !isAppMissing(id) {
            if let update = updates[id] {
                return .updateAvailable(installed: update.installedVersion ?? pkg.installedVersion, available: update.availableVersion)
            }
            return .installed(version: pkg.installedVersion)
        }
        if externallyInstalled[id] != nil { return .installedExternally }
        return .notInstalled
    }

    /// Updates shown to the user: installed, not a dependency, on this Mac, and visible with the current settings.
    /// An app moved to the Trash by hand (`isAppMissing`) has none, so neither Update All, automatic updates nor
    /// HopperyAgent put it back.
    public var pendingUpdates: [PendingUpdate] {
        // Register observation on the inputs, then serve the memoized result while they're unchanged.
        _ = installed; _ = updates; _ = snapshot.generatedAt; _ = openableApps; _ = hasFoundAppBundles
        let showCLI = preferences.showCommandLineTools
        let key = [installedRevision, updatesRevision, snapshotRevision, openableRevision, showCLI ? 1 : 0]
        if let cache = pendingCache, cache.key == key { return cache.value }
        let visible = updates.values.filter { update in
            guard let pkg = installed[update.appID], !pkg.isDependency else { return false }
            guard !isAppMissing(update.appID) else { return false }
            if !showCLI, app(update.appID)?.isCommandLine ?? (update.kind == .formula) { return false }
            return true
        }
        let names = Dictionary(uniqueKeysWithValues: visible.map { ($0.appID, Self.sortKey(app($0.appID)?.name ?? $0.token)) })
        let value = visible.sorted { (names[$0.appID] ?? "") < (names[$1.appID] ?? "") }
        pendingCache = (key, value)
        return value
    }

    /// The key the model's lists sort names by: case, diacritics and character width don't count.
    public static func sortKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Installed packages without the apps moved to the Trash by hand (`isAppMissing`): what Installed, this Mac's
    /// list for other Macs and the recommendations count as installed.
    var packagesOnThisMac: [InstalledPackage] {
        installed.values.filter { !isAppMissing($0.appID) }
    }

    /// Installed apps that are on this Mac (GUI first unless command line tools are visible), sorted by name.
    public var installedApps: [CatalogApp] {
        _ = installed; _ = snapshot.generatedAt; _ = openableApps; _ = hasFoundAppBundles
        let showCLI = preferences.showCommandLineTools
        let key = [installedRevision, snapshotRevision, openableRevision, showCLI ? 1 : 0]
        if let cache = installedAppsCache, cache.key == key { return cache.value }
        let apps = packagesOnThisMac
            .filter { !$0.isDependency }
            .compactMap { app($0.appID) }
            .filter { showCLI || !$0.isCommandLine }
            .map { (Self.sortKey($0.name), $0) }
            .sorted { $0.0 < $1.0 }
            .map(\.1)
        installedAppsCache = (key, apps)
        return apps
    }

    /// The package of an app or tool that is installed and on this Mac; nil for an app moved to the Trash by hand, so
    /// views treat that app as not installed.
    public func installedPackage(for id: AppID) -> InstalledPackage? {
        isAppMissing(id) ? nil : installed[id]
    }

    // MARK: - Toast

    /// Shows `text` as the toast. A `.done` toast goes after 4 s, the others after 8 s.
    public func showBanner(_ text: String, kind: BannerMessage.Kind) {
        bannerMessage = BannerMessage(text, kind: kind)
    }

    // MARK: - Package managers

    /// When a package manager was last updated: the later of what the manager reports and what Hoppery recorded.
    /// Every place that shows the date uses this, so the Updates row, the Homebrew page and Settings agree.
    public func lastManagerUpdate(_ kind: SourceKind) -> Date? {
        switch (managerStatus[kind]?.lastUpdated, preferences.lastUpdate(of: kind)) {
        case let (reported?, recorded?): max(reported, recorded)
        case let (reported?, nil): reported
        case let (nil, recorded?): recorded
        case (nil, nil): nil
        }
    }

    // MARK: - Internals

    func setInstalled(_ value: [AppID: InstalledPackage]) {
        if value != installed { installed = value }
    }

    func setUpdates(_ value: [AppID: PendingUpdate]) {
        // Hoppery's own cask updates through Sparkle: `brew upgrade` would quit and replace the running app.
        let value = value.filter { !isHopperyItself($0.key) }
        if value != updates { updates = value }
    }

    /// Hoppery's own cask, installed from its tap. Sparkle updates it and Uninstall Hoppery removes it; Homebrew never
    /// touches it while it runs.
    public func isHopperyItself(_ id: AppID) -> Bool {
        guard id.kind == .cask else { return false }
        if let bundleID = installed[id]?.bundleIdentifier { return bundleID == HopperyCode.appIdentifier }
        return app(id)?.isHoppery ?? (id == .hopperyCask)
    }

    /// Maps alias ids (a renamed package's old `cask:<token>`) to canonical catalog ids.
    /// - Parameter appID: where an entry keeps its own id, which is rewritten too.
    func canonicalized<Entry>(_ map: [AppID: Entry], appID: WritableKeyPath<Entry, AppID>) -> [AppID: Entry] {
        guard !snapshot.aliases.isEmpty else { return map }
        var out: [AppID: Entry] = [:]
        for (id, var entry) in map {
            let canonical = snapshot.aliases[id] ?? id
            entry[keyPath: appID] = canonical
            if out[canonical] == nil || canonical == id { out[canonical] = entry }
        }
        return out
    }

    /// - Parameter offers: the catalog's offers when it lists the package by name only; else the installed source.
    private func placeholderApp(for pkg: InstalledPackage, offers: [SourceOffer]? = nil) -> CatalogApp {
        CatalogApp(
            id: pkg.appID, kind: pkg.kind,
            // Homebrew's name for it, else the app's, else a tap package's short name ("tart", not
            // "openai/tools/tart"). A disabled cask's app may be gone, and its token isn't a name.
            name: pkg.displayName ?? pkg.appPath?.deletingPathExtension().lastPathComponent ?? TapName.shortName(pkg.token),
            summary: nil, version: pkg.installedVersion,
            bundleIdentifier: pkg.bundleIdentifier,
            isDeprecated: pkg.retirement != nil,
            isCommandLine: pkg.kind == .formula,
            offers: offers ?? [SourceOffer(sourceID: pkg.sourceID, sourceKind: sourceKind(of: pkg.sourceID),
                                           sourceName: sourceName(of: pkg),
                                           token: pkg.token, kind: pkg.kind, version: pkg.installedVersion)],
            retirement: pkg.retirement
        )
    }
}

/// A toast: one line of text and what kind of news it is.
public struct BannerMessage: Equatable, Sendable {
    /// What the toast tells, which sets its symbol and how long it stays.
    public enum Kind: Equatable, Sendable {
        /// Something finished ("Support information copied"): a checkmark, gone after 4 s.
        case done
        /// A neutral note: an info symbol, gone after 8 s.
        case info
        /// Something went wrong: a warning symbol, gone after 8 s.
        case problem
    }

    public var text: String
    public var kind: Kind

    public init(_ text: String, kind: Kind) {
        self.text = text
        self.kind = kind
    }
}
