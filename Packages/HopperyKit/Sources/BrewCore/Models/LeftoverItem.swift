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
            case .applicationSupport: "Files"
            case .caches: "Caches"
            case .preferences: "Settings"
            case .containers: "Saved Data"
            case .groupContainers: "Shared Data"
            case .savedState: "Saved Windows"
            case .logs: "Logs"
            case .httpStorages: "Web Storage"
            case .webKit: "Website Data"
            case .cookies: "Cookies"
            case .launchAgent: "Background Items"
            case .launchDaemon: "System Background Items"
            case .privilegedHelper: "Helper Tools"
            case .applicationScripts: "App Scripts"
            case .other: "Other"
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
    /// Whether the package manager's own cleanup (Homebrew's zap) runs on top of the checked items when an app is
    /// removed with its data: only when the scan found something and every item the package lists is checked.
    ///
    /// Nothing found means zap has nothing to do either; skipping it also avoids macOS's prompt for controlling
    /// System Events, which zap triggers for a login item the app never added.
    ///
    /// Never for an app with a container: macOS refuses to move a container, and zap's fallback then runs
    /// `chmod -R -N` through the container's links into Desktop and Downloads, stripping their "deny delete"
    /// protection. Hoppery trashes the container's contents itself (`TrashMover.trashContents(ofContainer:)`).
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
