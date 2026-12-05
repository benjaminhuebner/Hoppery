//
//  LeftoverItem.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.09.26.
//

import Foundation

/// A leftover file or folder belonging to an app (support files, caches, preferences …).
public struct LeftoverItem: Hashable, Sendable, Identifiable, Codable {
    public enum Kind: String, Codable, Sendable {
        case applicationSupport, caches, preferences, containers, groupContainers, savedState,
             logs, httpStorages, webKit, cookies, launchAgent, launchDaemon, privilegedHelper, applicationScripts, other
        /// What the files are to the user, not the Library folder they sit in.
        public var title: String {
            switch self {
            case .applicationSupport: String(localized: "Files", bundle: #bundle, comment: "Kind of app data.")
            case .caches: String(localized: "Caches", bundle: #bundle, comment: "Kind of app data.")
            case .preferences: String(localized: "Settings", bundle: #bundle, comment: "Kind of app data.")
            case .containers: String(localized: "Saved Data", bundle: #bundle, comment: "Kind of app data.")
            case .groupContainers: String(localized: "Shared Data", bundle: #bundle, comment: "Kind of app data.")
            case .savedState: String(localized: "Saved Windows", bundle: #bundle, comment: "Kind of app data.")
            case .logs: String(localized: "Logs", bundle: #bundle, comment: "Kind of app data.")
            case .httpStorages: String(localized: "Web Storage", bundle: #bundle, comment: "Kind of app data.")
            case .webKit: String(localized: "Website Data", bundle: #bundle, comment: "Kind of app data.")
            case .cookies: String(localized: "Cookies", bundle: #bundle, comment: "Kind of app data.")
            case .launchAgent: String(localized: "Background Items", bundle: #bundle, comment: "Kind of app data.")
            case .launchDaemon:
                String(localized: "System Background Items", bundle: #bundle, comment: "Kind of app data.")
            case .privilegedHelper: String(localized: "Helper Tools", bundle: #bundle, comment: "Kind of app data.")
            case .applicationScripts: String(localized: "App Scripts", bundle: #bundle, comment: "Kind of app data.")
            case .other: String(localized: "Other", bundle: #bundle, comment: "Kind of app data.")
            }
        }
    }

    public var url: URL
    public var kind: Kind
    public var sizeBytes: Int64?
    /// Requires administrator privileges to remove (e.g. /Library/LaunchDaemons).
    public var requiresAdmin: Bool

    public var id: String { url.path }

    public init(url: URL, kind: Kind, sizeBytes: Int64? = nil, requiresAdmin: Bool = false) {
        self.url = url; self.kind = kind; self.sizeBytes = sizeBytes; self.requiresAdmin = requiresAdmin
    }
}

extension LeftoverItem {
    /// Whether Homebrew's zap runs on top of the checked items: only when something was found and every declared item
    /// is checked (an empty zap still triggers macOS's System Events prompt). Never for an app with a container: zap's
    /// fallback runs `chmod -R -N` through the container's links into Desktop and Downloads.
    public static func usesPackageCleanup(found items: [LeftoverItem], listedByPackage declared: Set<ID>,
                                          selection: Set<ID>) -> Bool {
        guard !items.isEmpty, declared.isSubset(of: selection) else { return false }
        return !items.contains { $0.kind == .containers || $0.kind == .groupContainers }
    }

    /// One heading of an uninstall checklist and the items under it.
    public struct Group: Identifiable, Sendable {
        public let kind: Kind
        public let items: [LeftoverItem]
        public var id: String { kind.rawValue }
    }

    /// Checklist groups, one per kind: app-owned folders first, system integration last. Items sort by name.
    public static func grouped(_ items: [LeftoverItem]) -> [Group] {
        let byKind = Dictionary(grouping: items, by: \.kind)
        return Kind.displayOrder.compactMap { kind in
            guard let members = byKind[kind], !members.isEmpty else { return nil }
            let sorted = members.sorted {
                $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
            }
            return Group(kind: kind, items: sorted)
        }
    }
}

extension LeftoverItem.Kind {
    static let displayOrder: [Self] = [
        .applicationSupport, .containers, .groupContainers, .caches, .preferences, .savedState, .logs,
        .httpStorages, .webKit, .cookies, .applicationScripts, .launchAgent, .launchDaemon, .privilegedHelper, .other,
    ]
}

/// What the read-only scan for an app's data found, sorted by what its package lists for removal.
public struct AppDataScan: Sendable {
    public let items: [LeftoverItem]
    /// Listed by the package and clearly the app's own: checked from the start.
    public let owned: Set<LeftoverItem.ID>
    /// Listed by the package but not clearly the app's: unchecked, with a note.
    public let unclear: Set<LeftoverItem.ID>

    public init(items: [LeftoverItem], owned: Set<LeftoverItem.ID>, unclear: Set<LeftoverItem.ID>) {
        self.items = items; self.owned = owned; self.unclear = unclear
    }

    public func selected(_ selection: Set<LeftoverItem.ID>) -> [LeftoverItem] {
        items.filter { selection.contains($0.id) }
    }
}
