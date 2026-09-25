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
