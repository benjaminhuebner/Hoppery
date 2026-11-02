//
//  MacAppList.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// One Mac's apps as kept in iCloud (`AppListCloud`), the list in the same text as a list file (`AppList.text`).
/// Each Mac publishes its own (`HopperyModel.publishAppListToICloud`); the others offer to install from it.
public struct MacAppList: Hashable, Sendable, Codable, Identifiable {
    /// `MacIdentity.id`: stable on this Mac, different on every other one, also one set up with Migration Assistant.
    public var id: String
    /// The Mac's name from System Settings → General → Sharing.
    public var name: String
    public var updatedAt: Date
    /// The list as a list file's text, without the header.
    public var list: String

    public init(id: String, name: String, updatedAt: Date, list: String) {
        self.id = id; self.name = name; self.updatedAt = updatedAt; self.list = list
    }

    public var appList: AppList { AppList(parsing: list) }
}
