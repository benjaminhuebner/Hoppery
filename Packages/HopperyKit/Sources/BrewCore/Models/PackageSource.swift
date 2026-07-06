//
//  PackageSource.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import Foundation

/// A package manager Hoppery installs with. The order of `HopperyModel.sources` is the priority order: when
/// both offer the same app, the earlier one wins. Third-party taps come through Homebrew (`HomebrewTap`).
public struct PackageSource: Hashable, Codable, Sendable, Identifiable {
    public var id: SourceID
    public var kind: SourceKind
    public var name: String
    public var isEnabled: Bool
    public var homepage: URL?

    public init(id: SourceID, kind: SourceKind, name: String, isEnabled: Bool = true, homepage: URL? = nil) {
        self.id = id; self.kind = kind; self.name = name; self.isEnabled = isEnabled; self.homepage = homepage
    }

    /// Beta: off until turned on, which only expert mode offers.
    public static let zerobrew = PackageSource(id: .zerobrew, kind: .zerobrew, name: "zerobrew", isEnabled: false,
                                               homepage: URL(string: "https://github.com/zerobrewhq/zerobrew"))
    /// Required: the only package manager for Mac apps and third-party taps.
    public static let homebrew = PackageSource(id: .homebrew, kind: .homebrew, name: "Homebrew",
                                               homepage: URL(string: "https://brew.sh"))

    public var canBeTurnedOff: Bool { kind != .homebrew }

    /// In priority order.
    public static let defaults: [PackageSource] = [.zerobrew, .homebrew]
}
