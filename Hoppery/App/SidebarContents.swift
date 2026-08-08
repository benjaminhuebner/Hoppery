//
//  SidebarContents.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.08.26.
//

import BrewCore

/// What the sidebar offers right now. The sidebar draws it, the Store menu lists it and the window checks its page
/// against it, so the three never disagree about which destinations exist. Expert mode has both sides of the store
/// (`kinds`), each with its own charts and categories, and the Homebrew page.
struct SidebarContents: Equatable {
    let isExpert: Bool
    /// Another Mac's list with apps is in iCloud.
    let showsOtherMacs: Bool

    @MainActor
    init(model: HopperyModel) {
        isExpert = model.preferences.expertMode
        showsOtherMacs = model.showsOtherMacs
    }

    /// The sides of the store that have Charts and Categories of their own.
    var kinds: [PackageKind] { isExpert ? PackageKind.allCases : [.cask] }

    /// The top of the sidebar: Discover, then the charts.
    var store: [SidebarItem] { [.discover] + kinds.map(SidebarItem.charts) }

    /// Every category, per side: the row that closes that side's group of categories.
    var categories: [SidebarItem] { kinds.map(SidebarItem.categories) }

    /// My Apps.
    var library: [SidebarItem] {
        showsOtherMacs ? [.updates, .installed, .otherMacs] : [.updates, .installed]
    }

    /// Every destination but the pinned categories, top to bottom: the Store menu's, numbered ⌘1… in this order.
    var destinations: [SidebarItem] {
        store + categories + library + (isExpert ? [.homebrew] : [])
    }

    /// Whether the sidebar has the destination. A category of a side that is there counts whether or not it is
    /// pinned right now: taking the shown one out of the sidebar leaves its page open.
    func contains(_ item: SidebarItem) -> Bool {
        if case .category(_, let kind) = item { return kinds.contains(kind) }
        return destinations.contains(item)
    }

    /// Where the window goes when the destination it shows left the sidebar: the nearest one that is still there.
    func replacement(for item: SidebarItem) -> SidebarItem {
        switch item {
        // Expert mode was turned off: the same page of the apps.
        case .charts: .charts(.cask)
        case .categories, .category: .categories(.cask)
        // The last list of another Mac was removed.
        case .otherMacs: .installed
        default: .discover
        }
    }
}
