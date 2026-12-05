//
//  Routes.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.07.26.
//

import Foundation

/// Top-level sidebar destinations.
///
/// Charts and Categories exist once per side of the store (`CatalogApp.listedKind`); outside expert mode only the
/// `.cask` ones are offered (`SidebarContents` in the app target).
public enum SidebarItem: Hashable, Sendable, Identifiable {
    case discover
    /// The most installed packages of one side, three periods side by side.
    case charts(PackageKind)
    /// Every category that holds packages of one side.
    case categories(PackageKind)
    case updates
    case installed
    /// What the user's other Macs have and this one doesn't (their lists in iCloud).
    case otherMacs
    /// A category pinned to the sidebar; formula categories only in expert mode.
    case category(AppCategory, PackageKind)
    /// Expert mode: Homebrew, zerobrew, the sources, health and storage.
    case homebrew

    /// A stable name: the last page between launches, and the identity of the destination's navigation stack.
    public var id: String {
        switch self {
        case .discover: "discover"
        case .charts(let kind): "charts:\(kind.rawValue)"
        case .categories(let kind): "categories:\(kind.rawValue)"
        case .updates: "updates"
        case .installed: "installed"
        case .otherMacs: "otherMacs"
        case .category(let category, let kind): "category:\(kind.rawValue):\(category.rawValue)"
        case .homebrew: "homebrew"
        }
    }

    /// The destination `id` names; nil for a name no destination has.
    public init?(id: String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count > 1 ? parts[1] : nil) {
        case ("discover", nil): self = .discover
        case ("charts", let kind?): guard let kind = PackageKind(rawValue: kind) else { return nil }; self = .charts(kind)
        case ("categories", let kind?):
            guard let kind = PackageKind(rawValue: kind) else { return nil }
            self = .categories(kind)
        case ("updates", nil): self = .updates
        case ("installed", nil): self = .installed
        case ("otherMacs", nil): self = .otherMacs
        case ("category", let rest?):
            let named = rest.split(separator: ":", maxSplits: 1).map(String.init)
            guard named.count == 2, let kind = PackageKind(rawValue: named[0]) else { return nil }
            self = .category(AppCategory(rawValue: named[1]), kind)
        case ("homebrew", nil): self = .homebrew
        default: return nil
        }
    }

    /// The name in the sidebar and the Store menu: "Charts" outside expert mode, "Cask Charts" in it.
    public func title(expert: Bool) -> String {
        switch self {
        case .discover: String(localized: "Discover", bundle: #bundle, comment: "Sidebar row.")
        case .charts(let kind):
            switch (expert, kind) {
            case (false, _): String(localized: "Charts", bundle: #bundle, comment: "Sidebar row.")
            case (true, .cask): String(localized: "Cask Charts", bundle: #bundle, comment: "Sidebar row, expert mode.")
            case (true, .formula):
                String(localized: "Formula Charts", bundle: #bundle, comment: "Sidebar row, expert mode.")
            }
        case .categories(let kind):
            switch (expert, kind) {
            case (false, _): String(localized: "Categories", bundle: #bundle, comment: "Sidebar row.")
            case (true, .cask):
                String(localized: "Cask Categories", bundle: #bundle, comment: "Sidebar heading, expert mode.")
            case (true, .formula):
                String(localized: "Formula Categories", bundle: #bundle, comment: "Sidebar heading, expert mode.")
            }
        case .updates: String(localized: "Updates", bundle: #bundle, comment: "Sidebar row: the Updates page.")
        case .installed: String(localized: "Installed", bundle: #bundle, comment: "Sidebar row: the installed apps.")
        case .otherMacs: String(localized: "On Other Macs", bundle: #bundle, comment: "Sidebar row.")
        case .category(let category, _): category.title
        case .homebrew: "Homebrew"
        }
    }

    /// A destination of the formulae's side, whose sidebar symbol gets a Terminal badge (`SidebarSymbol`).
    public var isFormulaSide: Bool {
        switch self {
        case .charts(.formula), .categories(.formula), .category(_, .formula): true
        default: false
        }
    }

    public var symbolName: String {
        switch self {
        case .discover: "star"
        case .charts: "chart.bar"
        case .categories: "square.grid.2x2"
        case .updates: "arrow.down.circle"
        case .installed: "checkmark.circle"
        case .otherMacs: "desktopcomputer.and.macbook"
        case .category(let category, _): category.symbolName
        case .homebrew: "mug"
        }
    }
}

/// Values pushed onto the detail NavigationStack. Pushing an `AppID` opens the product page;
/// these routes open list pages. The app target registers a destination for each.
public enum StoreRoute: Hashable, Codable, Sendable {
    /// A category's packages on one side of the store.
    case category(AppCategory, kind: PackageKind)
    case collection(String)
    /// A chart on its own page, opening at `period` (charts without periods ignore it).
    case chart(ChartKind, period: ChartPeriod = .days30)
    /// What a third-party tap offers (`user/repository`).
    case tap(String)
    case developer(String)
    case newApps
    /// Expert mode: every tap in one table.
    case sources
}

/// What a search looks through. Only expert mode offers the choice.
public enum SearchScope: Hashable, Sendable, CaseIterable, Identifiable {
    case all
    case kind(PackageKind)

    public static let allCases: [SearchScope] = [.all, .kind(.cask), .kind(.formula)]

    public var id: String {
        switch self {
        case .all: "all"
        case .kind(let kind): kind.rawValue
        }
    }

    /// "All", "Casks", "Formulae".
    public var title: String {
        switch self {
        case .all: String(localized: "All", bundle: #bundle, comment: "Search scope: casks and formulae.")
        case .kind(let kind): kind.noun(expert: true).pluralTitle
        }
    }

    /// Whether the scope takes in that side of the store.
    public func includes(_ kind: PackageKind) -> Bool {
        switch self {
        case .all: true
        case .kind(let own): own == kind
        }
    }
}
