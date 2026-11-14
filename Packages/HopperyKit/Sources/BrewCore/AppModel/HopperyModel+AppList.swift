//
//  HopperyModel+AppList.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

// MARK: - Moving to a new Mac
//
// The user saves a list of their apps on the old Mac (`appListFile`) and opens it with Hoppery on the new one,
// which shows every entry with what it can do about it (`appListPlan`) and installs the chosen ones in one go
// (`installFromList`). The file is a Brewfile (`AppList`). Installing goes through `install(_:)`, so the questions
// about a blocked package manager and an untrusted tap, administrator rights, the lanes and safe mode work as for any
// Get.

/// One entry of a list being installed, as this Mac sees it.
public struct AppListPlanItem: Hashable, Sendable, Identifiable {
    public enum Status: Hashable, Sendable {
        /// Can be installed now.
        case available
        /// A package of a tap (a developer's source) that isn't on this Mac: installing adds and trusts the tap
        /// first, after asking.
        case needsTap(String)
        /// Already on this Mac, from a source or installed by hand.
        case installed
        /// Being installed right now.
        case installing
        /// Not known yet: the package manager or the catalog is still being looked at.
        case checking
        /// Needs a package manager that isn't installed.
        case needsManager(SourceKind)
        /// A command line tool (a formula, or a cask without an app) outside expert mode: the store has those only
        /// in expert mode, and the catalog lists no formulae until then.
        case needsExpertMode
        /// Known, but no source on this Mac can install it: its source is turned off.
        case notAvailable
        /// No source Hoppery knows offers it.
        case notInHoppery

        /// Whether the user can choose it for installing.
        public var isSelectable: Bool {
            switch self {
            case .available, .needsTap: true
            default: false
            }
        }
    }

    /// `AppList.Entry.key`: stable while the entry resolves differently (a source was added, the catalog loaded).
    public var id: String { entry.key }
    public let entry: AppList.Entry
    /// The catalog's id for it (canonical: a renamed package's current id).
    public let appID: AppID
    public let name: String
    public let isCommandLine: Bool
    public let status: Status

    public init(entry: AppList.Entry, appID: AppID, name: String, isCommandLine: Bool, status: Status) {
        self.entry = entry; self.appID = appID; self.name = name; self.isCommandLine = isCommandLine; self.status = status
    }

    /// The side of the store it belongs to (`CatalogApp.listedKind`).
    public var listedKind: PackageKind { isCommandLine ? .formula : .cask }
}

/// What `installFromList` started.
public struct AppListInstallResult: Hashable, Sendable {
    /// Every app handed to `install(_:)`. An install waiting for an answer (Xcode's license, an untrusted tap) is
    /// among them: it starts once the user answered.
    public var started: [AppID]
    /// Sentences for what couldn't start: a tap that couldn't be added, an app its source no longer lists.
    public var failures: [String]

    public init(started: [AppID] = [], failures: [String] = []) {
        self.started = started; self.failures = failures
    }
}

extension HopperyModel {
    // MARK: Export

    /// What the list of this Mac's apps holds: every cask a source installed, the formulae the user installed on
    /// purpose (never the dependencies Homebrew pulled in), and the third-party taps they come from. Only what
    /// Installed lists, so apps from the App Store or a download stay out; command line tools go in whether or not
    /// they are shown.
    /// - Parameter withEverySource: also the developers' sources nothing is installed from (iCloud's list; a saved
    ///   file names only the sources its apps need). Homebrew's own extra taps never count.
    public func exportedAppList(withEverySource: Bool = false) -> AppList {
        var entries: [AppList.Entry] = []
        var tapNames: Set<String> = withEverySource
            ? Set(tapCatalog.taps.filter { !$0.isOfficial }.map { $0.name.lowercased() }) : []
        for package in packagesOnThisMac where !package.isDependency {
            // A tap package's full name (`user/repo/name`), as Homebrew reports installed ones.
            guard let name = AppList.packageName(package.token) else { continue }
            entries.append(package.kind == .formula ? .formula(name) : .cask(name))
            if let tap = TapName.ofPackage(name) { tapNames.insert(tap) }
        }
        let taps = tapNames.map { name -> AppList.Tap in
            let known = tapCatalog.tap(named: name)
            return AppList.Tap(name: name, remote: known?.remote.flatMap { Self.customRemote($0, tap: name) },
                               isTrusted: known.map { $0.isTrusted && !$0.isOfficial } ?? false)
        }
        return AppList(taps: taps, entries: entries)
    }

    /// The file Hoppery saves: a two-line header saying where the list came from and what to do with it, then the
    /// list.
    /// - Parameter origin: this Mac's name, for the header.
    public func appListFile(origin: String?, savedAt date: Date = .now, timeZone: TimeZone = .current) -> String {
        let list = exportedAppList()
        let tools = list.entries.count { entry in
            switch entry {
            case .formula: true
            case .cask(let token): app(.cask(token))?.isCommandLine ?? false
            }
        }
        let apps = list.entries.count - tools
        var counts = [Self.count(apps, "app", "apps")]
        if tools > 0 { counts.append(Self.count(tools, "command line tool", "command line tools")) }
        let day = date.formatted(Date.FormatStyle(date: .long, time: .omitted,
                                                  locale: Locale(identifier: "en_US_POSIX"), timeZone: timeZone))
        let from = origin.map { " from \($0)" } ?? ""
        return list.text(header: [
            "\(counts.joined(separator: " and "))\(from), saved by Hoppery on \(day).",
            "To install them on another Mac, open this file there with Hoppery.",
        ])
    }

    /// Homebrew writes a tap's remote only when it isn't GitHub's default for the name (`Tap#default_remote`).
    private static func customRemote(_ remote: String, tap: String) -> String? {
        func normalized(_ value: String) -> String {
            var value = value.lowercased()
            if value.hasSuffix(".git") { value.removeLast(4) }
            while value.hasSuffix("/") { value.removeLast() }
            return value
        }
        return normalized(remote) == normalized(TapReference(name: tap).displayRemote) ? nil : remote
    }

    private static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        "\(value) \(value == 1 ? singular : plural)"
    }

    // MARK: Import

    /// Whether the catalog and the installed apps are loaded, so a list can be told apart into what's here, what
    /// can be installed and what Hoppery doesn't know. Before that every entry would look unknown.
    public var isReadyForAppList: Bool {
        !snapshot.isEmpty && hasLoadedInstalled
    }

    /// Each entry of `list` as this Mac sees it, in the list's order. Follows the model: once Homebrew is installed,
    /// a tap is added or command line tools are shown, the entries waiting for it become available.
    public func appListPlan(_ list: AppList) -> [AppListPlanItem] {
        list.entries.map(planItem(for:))
    }

    /// Installs the chosen entries. Taps they need are added first (the user was asked: adding a tap is their
    /// decision, and it trusts the tap), then the catalog is rebuilt so their apps are in it, then every app goes to
    /// `install(_:)` one after another, which queues them in their package manager's lane.
    public func installFromList(_ items: [AppListPlanItem], taps: [AppList.Tap] = []) async -> AppListInstallResult {
        var result = AppListInstallResult()
        var added = false

        var failedTaps: Set<String> = []
        for tap in Self.unique(items.compactMap { if case .needsTap(let tap) = $0.status { tap } else { nil } }) {
            guard tapCatalog.tap(named: tap) == nil else { continue }
            let remote = taps.first { $0.name == tap }?.remote
            do {
                try await addTap(TapReference(name: tap, remote: remote))
                added = true
            } catch {
                failedTaps.insert(tap)
                result.failures.append("\(tap): \(error.brewMessage)")
            }
        }
        // `addTap` reads the taps again; the catalog with their apps is needed now.
        if added { await refreshCatalog(policy: .preferCache) }

        for item in items {
            switch item.status {
            case .needsTap(let tap) where failedTaps.contains(tap): continue
            case .available, .needsTap: break
            default: continue
            }
            // Looked up again: the tap just added is what makes it known.
            let current = planItem(for: item.entry)
            guard app(current.appID) != nil else {
                result.failures.append("Couldn’t install \(item.name) because its source no longer offers it.")
                continue
            }
            if installed[current.appID] != nil { continue }
            // Nil when it waits for an answer (Xcode's license, an untrusted tap) or can't start; the model says why.
            _ = install(current.appID)
            result.started.append(current.appID)
        }
        return result
    }

    // MARK: Internals

    func planItem(for entry: AppList.Entry) -> AppListPlanItem {
        let (kind, token): (PackageKind, String) = switch entry {
        case .cask(let token): (.cask, token)
        case .formula(let name): (.formula, name)
        }
        let found = app(AppID(kind: kind, token: token))
        let id = found?.id ?? AppID(kind: kind, token: token)
        return AppListPlanItem(entry: entry, appID: id, name: found?.name ?? TapName.shortName(token),
                               isCommandLine: found?.isCommandLine ?? (kind == .formula),
                               status: listStatus(entry, id: id, app: found))
    }

    private func listStatus(_ entry: AppList.Entry, id: AppID, app: CatalogApp?) -> AppListPlanItem.Status {
        if installedPackage(for: id) != nil || externallyInstalled[id] != nil { return .installed }
        if let operation = activeOperation(for: id), operation.kind == .install { return .installing }
        guard isReadyForAppList else { return .checking }

        // Command line tools are installed only in expert mode: Installed would hide them afterwards, and the
        // catalog lists no formulae outside it.
        let isFormula = if case .formula = entry { true } else { false }
        if app?.isCommandLine ?? isFormula, !preferences.showCommandLineTools { return .needsExpertMode }
        // Expert mode was just turned on: the formulae arrive with the catalog being rebuilt.
        if isFormula, app == nil, isRefreshingCatalog { return .checking }

        // A tap's packages: the tap comes with Homebrew's own setup, so Homebrew first.
        if let tap = id.tap, tapCatalog.tap(named: tap) == nil {
            if let status = managerStatus[.homebrew], !status.isInstalled {
                return status == .unknown ? .checking : .needsManager(.homebrew)
            }
            return .needsTap(tap)
        }

        guard let app else { return .notInHoppery }
        if effectiveOffer(for: app) != nil { return .available }
        if let missing = missingManager(for: app) {
            return managerStatus[missing] == .unknown ? .checking : .needsManager(missing)
        }
        return .notAvailable
    }

    private static func unique<T: Hashable>(_ values: [T]) -> [T] {
        var seen: Set<T> = []
        return values.filter { seen.insert($0).inserted }
    }
}
