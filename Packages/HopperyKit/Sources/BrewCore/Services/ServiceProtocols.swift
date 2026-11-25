//
//  ServiceProtocols.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.07.26.
//

import Foundation
import Synchronization

// Service contracts. Implementations live in BrewCatalog, BrewEngine and BrewUninstall;
// HopperyModel only talks to these protocols, so features can be previewed with fakes.
// All implementations must be safe to call from any task (no main-actor work inside).

// MARK: - Package managers (zerobrew, Homebrew)

public enum PackageAction: String, Sendable, Hashable {
    case install, upgrade, uninstall, uninstallRemovingData, adopt
}

public protocol PackageBackend: Sendable {
    /// `.zerobrew` or `.homebrew`.
    var kind: SourceKind { get }

    /// Finds the executable, checks it runs, reports version and supported package kinds.
    func detect() async -> BackendStatus

    /// Everything installed by this manager. Casks report the real app version from the bundle's Info.plist
    /// when available (Caskroom versions go stale for self-updating apps).
    func installedPackages() async throws -> [InstalledPackage]

    /// Available updates. `includeSelfUpdating` adds casks with `auto_updates true` (Homebrew `--greedy`).
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate]

    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws
    /// Upgrades several packages that were started together, each reporting to its own operation.
    ///
    /// Homebrew runs them as one `brew upgrade` per package kind, which downloads all of them in parallel and then
    /// installs them one after another. Other managers upgrade them one by one (the default implementation).
    /// Never throws: every item gets its own outcome, and items missing from the result count as `.interrupted`.
    /// - Parameter control: cancels single items while the run goes on (`UpgradeControl.cancel(_:)`), and tells the
    ///   caller as soon as an item is done, before the whole run is (`UpgradeControl.reportUpgraded(_:)`).
    func upgrade(_ items: [UpgradeItem], control: UpgradeControl) async -> [String: UpgradeOutcome]
    /// `removeData`: also remove the app's support files (Homebrew `--zap`).
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws
    /// Take over an app that is already in /Applications (Homebrew `--adopt`).
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws

    /// Installs the package manager itself (onboarding / settings). May prompt for an admin password.
    func installManager(reporter: OperationReporter) async throws
    /// Updates the package manager itself and its package index.
    func updateManager(reporter: OperationReporter) async throws
    /// The newer version of the package manager itself that `updateManager` would install, or nil when the
    /// installed one is current, this copy updates some other way, or it can't be told (offline).
    func availableManagerUpdate() async -> String?

    /// The command a given action would run, for display in expert mode (e.g. `brew install --cask firefox`).
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String
    /// The command installing `token` runs on this Mac right now. `commandPreview(.install, …)` unless the manager
    /// does something else, e.g. Homebrew reinstalls a cask whose app was trashed by hand (`brew reinstall --cask x`).
    func installCommandPreview(token: String, kind: PackageKind) -> String

    /// Removes a blocker that `detect()` reported (`BackendStatus.blocker`). May prompt for an admin password.
    func resolve(_ blocker: BackendBlocker, reporter: OperationReporter) async throws

    // Third-party taps (Homebrew only; see `HomebrewTap`).

    /// The taps besides homebrew/core and homebrew/cask, and what the packages Homebrew trusts in them are. Read-only.
    /// - Parameter previous: the last result. A tap whose details can't be read this time keeps the ones from it.
    /// - Throws: when the taps can't be listed at all; the caller then keeps what it has.
    func tapCatalog(previous: TapCatalog) async throws -> TapCatalog
    /// The tap `token` (a full `user/repository/name`) comes from, when Homebrew won't load it because nobody trusted
    /// the tap yet; nil when it would, or for a package without a tap. Read-only.
    func untrustedTap(of token: String, kind: PackageKind) async -> String?
    /// Adds a tap (`brew tap`). It isn't trusted by that.
    func addTap(_ tap: TapReference, reporter: OperationReporter) async throws
    /// Removes a tap (`brew untap`). Homebrew refuses while packages from it are installed.
    func removeTap(_ name: String, reporter: OperationReporter) async throws
    /// Trusts a tap, so Homebrew loads all its packages (`brew trust`, Homebrew 7).
    func trustTap(_ name: String, reporter: OperationReporter) async throws

    // Housekeeping. Managers without it do nothing.

    /// Removes what the manager keeps but no longer needs: old versions and downloads (`brew cleanup`, `zb gc`).
    /// Never removes a package, and never a dependency on its own (`removeDependencies`).
    /// - Parameter automatic: not started by the user; a manager configured not to clean up by itself
    ///   (Homebrew's `HOMEBREW_NO_INSTALL_CLEANUP`) is left alone then.
    /// - Returns: what it freed, or nil when it didn't run.
    func cleanUp(automatic: Bool, reporter: OperationReporter) async throws -> CleanupResult?
    /// How many bytes `cleanUp` would free now (`brew cleanup --dry-run`), or nil when that can't be told. Read-only.
    func cleanupEstimate() async -> Int64?
    /// Packages that were installed only as another package's dependency and that nothing needs any more
    /// (`brew autoremove --dry-run`). Read-only.
    func unneededDependencies() async throws -> [String]
    /// Removes those of `names` that are still unneeded right now; the user saw the list first.
    func removeDependencies(_ names: [String], reporter: OperationReporter) async throws -> CleanupResult
    /// Looks for problems with the manager itself and repairs what it safely can (`brew doctor`).
    /// - Returns: nil when the manager can't be checked (not installed, no machine-readable report).
    func checkHealth(_ request: HealthCheckRequest, reporter: OperationReporter) async -> HealthReport?
    /// The report of a health check the manager ran on its own after a command failed, once; nil when there's none
    /// since the last call.
    func takeHealthReport() -> HealthReport?
    /// Does what the notice's button offers: "Repair…" runs the repairs that need administrator rights (with the
    /// password prompt when there's no helper), "Install…" opens Apple's installer.
    /// - Returns: the new report when the manager was checked again.
    func resolveNotice(_ notice: HomebrewNotice, reporter: OperationReporter) async throws -> HealthReport?

    /// Runs a command typed into the expert console: the manager's program with these arguments, in the environment
    /// Hoppery's own commands get. Every line goes to `onLine`; `sudo` asks in Hoppery's dialog, never with a kept
    /// password.
    /// - Returns: the exit status.
    func runConsoleCommand(_ arguments: [String], onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32
}

extension PackageBackend {
    public func installCommandPreview(token: String, kind: PackageKind) -> String {
        commandPreview(.install, token: token, kind: kind)
    }

    public func runConsoleCommand(_ arguments: [String],
                                  onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32 {
        throw BrewError.unsupported("\(kind.displayName) doesn’t run commands from the console.")
    }

    /// Managers without blockers have nothing to resolve.
    public func resolve(_ blocker: BackendBlocker, reporter: OperationReporter) async throws {
        throw BrewError.unsupported("\(kind.displayName) has nothing to resolve here.")
    }

    /// Managers without taps have none.
    public func tapCatalog(previous: TapCatalog) async throws -> TapCatalog { TapCatalog(refreshedAt: .now) }

    public func untrustedTap(of token: String, kind: PackageKind) async -> String? { nil }

    public func addTap(_ tap: TapReference, reporter: OperationReporter) async throws {
        throw BrewError.unsupported("\(kind.displayName) can’t add taps.")
    }

    public func removeTap(_ name: String, reporter: OperationReporter) async throws {
        throw BrewError.unsupported("\(kind.displayName) can’t remove taps.")
    }

    public func trustTap(_ name: String, reporter: OperationReporter) async throws {
        throw BrewError.unsupported("\(kind.displayName) has no taps to trust.")
    }

    /// Managers that can't tell report nothing, so no Update button appears for them.
    public func availableManagerUpdate() async -> String? { nil }

    /// Managers without housekeeping keep nothing to clean up and have nothing to check.
    public func cleanUp(automatic: Bool, reporter: OperationReporter) async throws -> CleanupResult? { nil }

    public func cleanupEstimate() async -> Int64? { nil }

    public func unneededDependencies() async throws -> [String] { [] }

    public func removeDependencies(_ names: [String], reporter: OperationReporter) async throws -> CleanupResult {
        throw BrewError.unsupported("\(kind.displayName) doesn’t remove dependencies on their own.")
    }

    public func checkHealth(_ request: HealthCheckRequest, reporter: OperationReporter) async -> HealthReport? { nil }

    public func takeHealthReport() -> HealthReport? { nil }

    public func resolveNotice(_ notice: HomebrewNotice, reporter: OperationReporter) async throws -> HealthReport? {
        throw BrewError.unsupported("\(kind.displayName) can’t do that.")
    }

    /// One after another with `upgrade(token:kind:reporter:)`. A cancel stops the item that runs (with the usual
    /// point-of-no-return rules of the backend) and skips items that haven't started.
    public func upgrade(_ items: [UpgradeItem], control: UpgradeControl) async -> [String: UpgradeOutcome] {
        var outcomes: [String: UpgradeOutcome] = [:]
        for item in items {
            if control.isCancelled(item.token) {
                outcomes[item.token] = .cancelled
                continue
            }
            let task = Task { try await upgrade(token: item.token, kind: item.kind, reporter: item.reporter) }
            control.setHandler { token in if token == item.token { task.cancel() } }
            if control.isCancelled(item.token) { task.cancel() }  // asked between the check and the handler
            do {
                try await task.value
                outcomes[item.token] = .succeeded
                control.reportUpgraded(item.token)
            } catch where error.isCancellation {
                outcomes[item.token] = .cancelled
            } catch {
                outcomes[item.token] = .failed(error)
            }
        }
        control.setHandler(nil)
        return outcomes
    }
}

// MARK: - Upgrades started together

/// One package of `PackageBackend.upgrade(_:control:)`, with the reporter of its own operation.
public struct UpgradeItem: Sendable {
    public var token: String
    public var kind: PackageKind
    public var reporter: OperationReporter

    public init(token: String, kind: PackageKind, reporter: OperationReporter) {
        self.token = token; self.kind = kind; self.reporter = reporter
    }
}

/// How one package of an upgrade run ended.
public enum UpgradeOutcome: Sendable {
    case succeeded
    case failed(any Error)
    /// Its cancel was honoured: it was stopped (or skipped) before it began installing.
    case cancelled
    /// The run stopped because another package was cancelled, before this one began installing. Nothing changed
    /// for it; run it again.
    case interrupted

    public var isSucceeded: Bool {
        if case .succeeded = self { return true }
        return false
    }
}

/// Cancels single packages of a running upgrade run. The model asks; the backend decides when stopping is safe.
public final class UpgradeControl: Sendable {
    private struct State {
        var cancelled: Set<String> = []
        var handler: (@Sendable (String) -> Void)?
        var upgradedHandler: (@Sendable (String) -> Void)?
    }
    private let state = Mutex(State())

    public init() {}

    /// Asks to drop `token` from the run. Recorded first, so a backend that checks `isCancelled(_:)` later sees it
    /// even when no handler was set yet.
    public func cancel(_ token: String) {
        let handler = state.withLock { state in
            state.cancelled.insert(token).inserted ? state.handler : nil
        }
        handler?(token)
    }

    /// Whether the user asked to drop `token`.
    public func isCancelled(_ token: String) -> Bool {
        state.withLock { $0.cancelled.contains(token) }
    }

    /// Called (on the caller's thread) for every later `cancel(_:)`. The backend sets it while a process runs, to
    /// stop it; nil removes it.
    public func setHandler(_ handler: (@Sendable (String) -> Void)?) {
        state.withLock { $0.handler = handler }
    }

    /// The backend: `token` is done before the whole run is (Homebrew printed its success line, or its section ended
    /// without an error), so its operation can finish now. Provisional: the outcome `upgrade(_:control:)` returns,
    /// read from Homebrew's JSON, has the last word and may still say it failed.
    public func reportUpgraded(_ token: String) {
        let handler = state.withLock { $0.upgradedHandler }
        handler?(token)
    }

    /// The caller: called (on the backend's thread) for every `reportUpgraded(_:)`.
    public func setUpgradedHandler(_ handler: (@Sendable (String) -> Void)?) {
        state.withLock { $0.upgradedHandler = handler }
    }
}

// MARK: - Catalog

public enum CachePolicy: Sendable, Hashable {
    /// Only use what's on disk. Returns quickly; may be empty on first launch.
    case cachedOnly
    /// Use cached data when younger than the refresh interval, otherwise revalidate (ETag).
    case preferCache
    /// Always revalidate with the network (still uses ETags).
    case reload
}

public struct CatalogBuildInput: Sendable, Hashable {
    /// Sources in priority order (index 0 = highest priority). Disabled sources are ignored.
    public var sources: [PackageSource]
    /// Package kinds each manager can install on this machine (from `BackendStatus.supportedKinds`).
    public var managerCapabilities: [SourceKind: Set<PackageKind>]
    /// Include formulae (command line tools). Fetching formula.json is skipped when false.
    public var includeCommandLineTools: Bool
    /// Hoppery API base URL.
    public var apiBaseURL: URL
    /// The third-party taps on this Mac and what they offer, read from Homebrew (`HopperyModel.tapCatalog`).
    public var tapCatalog: TapCatalog

    public init(sources: [PackageSource], managerCapabilities: [SourceKind: Set<PackageKind>],
                includeCommandLineTools: Bool, apiBaseURL: URL, tapCatalog: TapCatalog = .empty) {
        self.sources = sources; self.managerCapabilities = managerCapabilities
        self.includeCommandLineTools = includeCommandLineTools; self.apiBaseURL = apiBaseURL
        self.tapCatalog = tapCatalog
    }
}

public protocol CatalogService: Sendable {
    /// Fetches (or loads from cache) Homebrew casks/formulae, analytics, the curated Hoppery catalog and
    /// CaskFlow categories, then merges everything into a de-duplicated snapshot.
    ///
    /// Merge rules:
    /// - One `CatalogApp` per `AppID`; a renamed package's old id is an alias of the new one.
    /// - `offers` contains one offer per *enabled* source able to install the package, sorted by source order.
    ///   zerobrew offers formulae and the casks that are only command line binaries (it can't install app casks).
    /// - Metadata precedence: curated catalog > Homebrew.
    /// - Disabled/font casks are excluded. Deprecated ones are kept but flagged.
    /// - Packages of third-party taps (`CatalogBuildInput.tapCatalog`) are named by their full token
    ///   (`cask:user/repository/token`), offered by Homebrew only and belong to no category, so they show up in search
    ///   and Installed but not on Discover, in Charts or in categories.
    func loadSnapshot(_ input: CatalogBuildInput, policy: CachePolicy) async throws -> CatalogSnapshot

    /// Lazily fetched extras for the detail page (App Store match by bundle id, GitHub repo, homepage og:image).
    /// Cached; never throws (returns `.empty` on failure).
    func enrichment(for app: CatalogApp) async -> AppEnrichment

    /// The extras an earlier lookup found, however old: the product page shows them at once and then asks
    /// `enrichment(for:)` for the current ones. Nil when nothing is kept. Makes no request.
    func keptEnrichment(for app: CatalogApp) async -> AppEnrichment?

    /// Screenshots for pages that show one picture per app (Discover). May answer from an older result than
    /// `enrichment(for:)`, and asks GitHub's API (60 requests an hour) only when nothing else has a picture, so these
    /// pages don't use up what product pages need.
    func screenshots(for app: CatalogApp) async -> [URL]

    /// Removes all cached catalog data.
    func clearCache() async
}

extension CatalogService {
    public func keptEnrichment(for app: CatalogApp) async -> AppEnrichment? { nil }

    public func screenshots(for app: CatalogApp) async -> [URL] {
        guard app.screenshots.isEmpty else { return app.screenshots }
        return await enrichment(for: app).screenshots
    }
}

/// Asks the server a cask downloads from how large the file is (`LiveCatalogService`). Kept apart from
/// `CatalogService`, so the catalogs of previews and tests, which don't adopt it, never reach a vendor's server.
public protocol DownloadSizeService: Sendable {
    /// The size in bytes of the app's download as its server reports it, or nil when it can't be told. Cached per
    /// address; concurrent requests for one address share one lookup.
    func downloadSize(for app: CatalogApp) async -> Int64?
}

// MARK: - Artwork

public struct ArtworkRequest: Sendable, Hashable {
    public var appID: AppID
    public var name: String
    /// Explicit icon (curated catalog). Tried after the installed app's own icon.
    public var iconURL: URL?
    public var bundleIdentifier: String?
    /// Installed .app bundle, if any. Its real icon always wins.
    public var appPath: URL?
    public var hasCaskFlowIcon: Bool
    /// The app's own pages, where an app without an icon in the catalog (a tap package) may show one: its GitHub
    /// repository, then its homepage. Tried last. Empty for everything else.
    public var iconPages: [URL]

    public init(appID: AppID, name: String, iconURL: URL? = nil, bundleIdentifier: String? = nil,
                appPath: URL? = nil, hasCaskFlowIcon: Bool = true, iconPages: [URL] = []) {
        self.appID = appID; self.name = name; self.iconURL = iconURL; self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath; self.hasCaskFlowIcon = hasCaskFlowIcon; self.iconPages = iconPages
    }
}

public protocol ArtworkService: Sendable {
    /// Icon image data (PNG/ICNS/any ImageIO format), memory + disk cached.
    /// Order: installed app icon → explicit iconURL → CaskFlow (casks) → App Store artwork (bundle id match) → the
    /// icon the app's own pages show (`ArtworkRequest.iconPages`).
    /// Returns nil when nothing was found; the UI then draws a monogram tile.
    func iconData(for request: ArtworkRequest) async -> Data?
    /// Arbitrary image (screenshots, story art), memory + disk cached.
    func imageData(at url: URL) async -> Data?
    /// Removes cached artwork (memory and disk).
    func clearCache() async
}

extension ArtworkService {
    public func clearCache() async {}
}

// MARK: - Leftovers

public protocol LeftoverService: Sendable {
    /// Finds support files for an app. `declaredPaths` (a cask's `zap`) are checked first;
    /// heuristic matches by bundle id / name follow. Never includes user documents or Keychain items.
    func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem]
    /// Moves items to the Trash (admin-only items go through one authorization prompt). The app is the one `scan` was
    /// asked about: it says which of the items in macOS's folders are its own.
    func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                     reporter: OperationReporter) async throws
}

// MARK: - Container

/// Everything HopperyModel needs. Built by the app target (live) or `BrewServices.preview` (fakes).
public struct BrewServices: Sendable {
    public var catalog: any CatalogService
    public var artwork: any ArtworkService
    public var backends: [SourceKind: any PackageBackend]
    public var leftovers: any LeftoverService
    /// Registers the updater and the helper with macOS (`NoSystemIntegration` in previews, tests and Debug builds).
    public var system: any SystemIntegrating
    /// The lists of the user's Macs in iCloud (`NoAppListCloud` where this copy can't use iCloud).
    public var appListCloud: any AppListCloud

    public init(catalog: any CatalogService, artwork: any ArtworkService, backends: [SourceKind: any PackageBackend],
                leftovers: any LeftoverService, system: any SystemIntegrating = NoSystemIntegration(),
                appListCloud: any AppListCloud = NoAppListCloud()) {
        self.catalog = catalog; self.artwork = artwork; self.backends = backends; self.leftovers = leftovers
        self.system = system; self.appListCloud = appListCloud
    }
}
