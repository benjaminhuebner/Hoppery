//
//  AppNavigation.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.07.26.
//

import BrewCore
import BrewDesign
import Observation
import SwiftUI

/// Window navigation state: the sidebar selection, the shown destination's detail stack and the search query. The
/// search keeps its own stack, so clearing the query restores the page. `isSearching` is stored so views that only
/// need to know whether a search runs don't re-render on every keystroke.
@Observable
final class AppNavigation {
    private(set) var selection: SidebarItem = .discover {
        didSet {
            UserDefaults.standard.set(selection.id, forKey: Self.lastPageKey)
            keepShownStack()
        }
    }
    /// The pages pushed over the shown destination's start page. Empty after every `show(_:)`.
    private var destinationPath = NavigationPath()
    /// The search's own stack (a product page opened from the results).
    private var searchPath = NavigationPath()

    enum Stack: Hashable {
        case search
        case destination(SidebarItem)

        /// The identity of its `NavigationStack`: every destination has its own, so switching never animates a push
        /// or pop.
        var id: String {
            switch self {
            case .search: "search"
            case .destination(let item): item.id
            }
        }
    }

    var currentStack: Stack { isSearching ? .search : .destination(selection) }

    /// The stacks the detail column keeps, in the order they were first shown: the shown one and up to
    /// `keptDestinations` destinations shown before it. Coming back to one shows it as it was left; building a whole
    /// page again took up to a second. The search's stack goes with the query.
    private(set) var keptStacks: [Stack] = []
    @ObservationIgnored private var lastShown: [Stack: Int] = [:]
    /// Each kept stack's visibility, the same object for as long as the stack is kept.
    @ObservationIgnored private var visibilities: [Stack: PageVisibility] = [:]
    @ObservationIgnored private var showCount = 0
    private static let keptDestinations = 8

    /// Whether a destination's page stays once another one is shown. Not the pages that are a `List`: their rows are
    /// AppKit's table rows, which leave the window and come back on every switch, and kept they made every switch
    /// cost several hundred milliseconds.
    private static func keepsPage(_ stack: Stack) -> Bool {
        switch stack {
        case .search: true
        case .destination(let item): item != .installed && item != .otherMacs
        }
    }

    private func keepShownStack() {
        let shown = currentStack
        showCount += 1
        lastShown[shown] = showCount
        var kept = keptStacks.filter { stack in
            stack == shown || (stack == .search ? isSearching : Self.keepsPage(stack))
        }
        if !kept.contains(shown) { kept.append(shown) }
        let destinations = kept.filter { $0 != .search && $0 != shown }
        if destinations.count >= Self.keptDestinations,
           let oldest = destinations.min(by: { lastShown[$0, default: 0] < lastShown[$1, default: 0] }) {
            kept.removeAll { $0 == oldest }
            lastShown[oldest] = nil
        }
        if kept != keptStacks { keptStacks = kept }
        updateVisibilities()
    }

    /// Whether `stack` is the shown one, for the pages in it.
    func visibility(of stack: Stack) -> PageVisibility {
        if let visibility = visibilities[stack] { return visibility }
        let visibility = PageVisibility(isShown: stack == currentStack)
        visibilities[stack] = visibility
        return visibility
    }

    private func updateVisibilities() {
        let shown = currentStack
        visibilities = visibilities.filter { keptStacks.contains($0.key) }
        for (stack, visibility) in visibilities where visibility.isShown != (stack == shown) {
            visibility.isShown = stack == shown
        }
    }

    /// Lets go of the kept pages of destinations the sidebar no longer has (expert mode turned off, a category
    /// unpinned).
    func forgetStacks(notIn contents: SidebarContents) {
        let kept = keptStacks.filter { stack in
            guard case .destination(let item) = stack else { return true }
            return item == selection || contents.contains(item)
        }
        if kept != keptStacks { keptStacks = kept }
        updateVisibilities()
    }

    /// The path of the shown stack.
    var path: NavigationPath {
        get { path(of: currentStack) }
        set { setPath(newValue, of: currentStack) }
    }

    /// The path of `stack`, for that stack's `NavigationStack`. Only the shown stack writes: a stack that is being
    /// taken down (the destination's when a search starts, the search's when it is cleared) can hand back an empty
    /// path, which must not throw away the page the destination was left on.
    func binding(for stack: Stack) -> Binding<NavigationPath> {
        Binding(
            get: { [unowned self] in self.path(of: stack) },
            set: { [unowned self] in
                guard stack == self.currentStack else { return }
                self.setPath($0, of: stack)
            }
        )
    }

    private func path(of stack: Stack) -> NavigationPath {
        switch stack {
        case .search: searchPath
        // A destination that isn't shown has no pages: it comes back on its start page.
        case .destination(let item): item == selection ? destinationPath : NavigationPath()
        }
    }

    private func setPath(_ newValue: NavigationPath, of stack: Stack) {
        let old = path(of: stack)
        // Going back remembers the page for Forward; opening another page forgets it.
        if !isMovingThroughHistory {
            if newValue.count < old.count, let page = old.codable {
                forward[stack, default: []].append(page)
            } else if newValue.count > old.count {
                forward[stack] = []
            }
        }
        switch stack {
        case .search: searchPath = newValue
        case .destination(let item): if item == selection { destinationPath = newValue }
        }
    }

    /// Each stack's pages to go forward to (whole stacks, the last one first).
    private var forward: [Stack: [NavigationPath.CodableRepresentation]] = [:]
    private var isMovingThroughHistory = false

    var canGoForward: Bool { !(forward[currentStack] ?? []).isEmpty }

    var stackID: String { currentStack.id }

    /// Hoppery opens on the page it was left on.
    private static let lastPageKey = "Hoppery.lastPage"

    var searchText = "" {
        didSet {
            let searching = Self.isQuery(searchText)
            if searching != isSearching { isSearching = searching }
            // Typing shows the results page, even when a product page was pushed on top of it.
            if searching, !searchPath.isEmpty { searchPath = NavigationPath() }
        }
    }

    private(set) var isSearching = false {
        didSet { keepShownStack() }
    }

    /// Incremented by ⌘F; the sidebar's search field takes keyboard focus when it changes.
    private(set) var searchFocusRequest = 0

    /// Whether expert mode's console is expanded; remembered between launches.
    var showsConsole = UserDefaults.standard.bool(forKey: AppNavigation.showsConsoleKey) {
        didSet { UserDefaults.standard.set(showsConsole, forKey: AppNavigation.showsConsoleKey) }
    }

    private static let showsConsoleKey = "Hoppery.showsConsole"

    init() {
        // Not On Other Macs: whether the sidebar has it is known only once iCloud's lists are read.
        if let last = UserDefaults.standard.string(forKey: Self.lastPageKey), let item = SidebarItem(id: last),
           item != .otherMacs {
            selection = item
        }
        #if DEBUG
        if let page = LaunchOptions.page, let item = Self.debugItem(page) { selection = item }
        if let search = LaunchOptions.search {
            searchText = search
            isSearching = Self.isQuery(search)
        }
        if let open = LaunchOptions.openAppID { path.append(AppID(rawValue: open)) }
        if let route = LaunchOptions.route.flatMap(Self.debugRoute) { path.append(route) }
        #endif
        // Only the page the window opens on; the assignments above may have kept another one.
        keptStacks = []
        lastShown = [:]
        keepShownStack()
    }

    /// Shows a sidebar destination's start page, also for the destination already shown: ends the search, pops every
    /// page and clears Forward.
    func show(_ item: SidebarItem) {
        SearchFocusRelease.releasePageFocus()
        if !searchText.isEmpty { searchText = "" }
        if selection != item { selection = item }
        if !destinationPath.isEmpty { destinationPath = NavigationPath() }
        if !forward.isEmpty { forward = [:] }
    }

    /// Ends the search and pushes a page another window asked for (Settings → Sources → Show Apps) onto the current
    /// destination's stack.
    func open(_ route: StoreRoute) {
        SearchFocusRelease.releasePageFocus()
        if !searchText.isEmpty { searchText = "" }
        path.append(route)
    }

    /// Pops the top page of the detail stack (Forward brings it back).
    func goBack() {
        guard !path.isEmpty else { return }
        SearchFocusRelease.releasePageFocus()
        path.removeLast()
    }

    /// Shows the page the last Back left.
    func goForward() {
        guard let page = forward[currentStack]?.popLast() else { return }
        SearchFocusRelease.releasePageFocus()
        isMovingThroughHistory = true
        path = NavigationPath(page)
        isMovingThroughHistory = false
    }

    func focusSearch() {
        searchFocusRequest &+= 1
    }

    private static func isQuery(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    #if DEBUG
    private static func debugItem(_ page: String) -> SidebarItem? {
        switch page {
        case "discover": .discover
        case "charts": .charts(.cask)
        case "categories": .categories(.cask)
        case "formulacharts": .charts(.formula)
        case "formulacategories": .categories(.formula)
        case "updates": .updates
        case "installed": .installed
        case "othermacs": .otherMacs
        case "homebrew": .homebrew
        // "activity" opens the Activity Log window instead (see `DebugLaunchActions`).
        default:
            page.hasPrefix("category:") ? .category(AppCategory(rawValue: String(page.dropFirst(9))), .cask) : nil
        }
    }

    private static func debugRoute(_ route: String) -> StoreRoute? {
        switch route {
        case "trending": .chart(.trending)
        case "top": .chart(.topCasks)
        case "new": .newApps
        case "sources": .sources
        default:
            if route.hasPrefix("collection:") {
                .collection(String(route.dropFirst(11)))
            } else if route.hasPrefix("developer:") {
                .developer(String(route.dropFirst(10)))
            } else if route.hasPrefix("tap:") {
                .tap(String(route.dropFirst(4)))
            } else {
                nil
            }
        }
    }
    #endif
}
