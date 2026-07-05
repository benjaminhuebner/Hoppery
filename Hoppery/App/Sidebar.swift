//
//  Sidebar.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The main window's sidebar: the native source list with 13 pt labels and 38 pt rows. What it offers is
/// `SidebarContents`; a click on a row always shows that destination's start page (`AppNavigation.show`, and
/// `SidebarReselect` for the row that is already selected).
///
/// 1. Discover and Charts (in expert mode Cask Charts and Formula Charts).
/// 2. **Categories**: the pinned categories (drag to reorder, "Remove from Sidebar" in the context menu), then All
///    Categories. Expert mode has two such groups, **Cask Categories** and **Formula Categories**, each with its own
///    pinned categories.
/// 3. **My Apps**: Updates (with a count badge), Installed and, while another Mac's list with apps is in iCloud, On
///    Other Macs.
///
/// In expert mode **Homebrew** sits at the bottom, under every row. The selection is the system's neutral highlight,
/// never the accent color over the whole row (`SidebarWidthPin` keeps the list from taking keyboard focus, which is
/// what would tint it). The sidebar can't be hidden.
struct Sidebar: View {
    @EnvironmentModel private var model
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        let contents = SidebarContents(model: model)

        List(selection: Binding<SidebarItem?>(
            get: { navigation.isSearching ? nil : navigation.selection },
            set: { item in
                if let item { show(item) }
            }
        )) {
            Section {
                ForEach(contents.store) { row($0) }
            }
            // One group per side of the store, each with that side's pinned categories.
            ForEach(contents.kinds, id: \.self) { kind in
                Section {
                    pinnedRows(of: kind)
                    row(.categories(kind), title: "All Categories")
                } header: {
                    SidebarHeading(SidebarItem.categories(kind).title(expert: contents.isExpert))
                }
            }
            Section {
                ForEach(contents.library) { item in
                    row(item, badge: item == .updates ? model.pendingUpdates.count : 0)
                }
            } header: {
                SidebarHeading("My Apps")
            }
        }
        .listStyle(.sidebar)
        .environment(\.sidebarRowSize, .medium)
        // The list reports a click only when it changes the selection: a click on the row of the destination that
        // is already shown (with a page open under it) leads to its start page through this.
        .background {
            SidebarReselect { show(navigation.selection) }
        }
        // Room above the first row.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 8)
        }
        // A bar, not an inset: rows that scroll under it get the system's scroll edge effect.
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if contents.isExpert {
                HomebrewSidebarButton(isCurrent: isCurrent(.homebrew)) { navigation.show(.homebrew) }
            }
        }
    }

    /// Shows a destination's start page without animation, whatever transaction the list's selection comes in.
    private func show(_ item: SidebarItem) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { navigation.show(item) }
    }

    /// A destination's row, named as the mode names it ("Charts"; "Cask Charts" in expert mode) unless `title` says
    /// otherwise. The tag must be the outermost modifier, or List selection can't see it.
    private func row(_ item: SidebarItem, title: String? = nil, badge: Int = 0) -> some View {
        // The two Macs are twice as wide as the other symbols: drawn smaller, they stay in the symbols' column.
        SidebarLabel(title: title ?? item.title(expert: model.preferences.expertMode), systemImage: item.symbolName,
                     isCurrent: isCurrent(item), symbolSize: item == .otherMacs ? 11.5 : 15,
                     isFormulaSide: item.isFormulaSide)
            // The system's sidebar badge; 0 shows none.
            .badge(badge)
            .tag(item)
    }

    /// One side's categories in the sidebar: drag to reorder, "Remove from Sidebar" in the context menu.
    private func pinnedRows(of kind: PackageKind) -> some View {
        let preferences = model.preferences
        return ForEach(preferences.pinnedCategories(of: kind)) { category in
            // A pinned category is exactly a sidebar row; the tag stays the outermost modifier.
            SidebarLabel(title: category.title, systemImage: category.symbolName,
                         isCurrent: isCurrent(.category(category, kind)), isFormulaSide: kind == .formula)
                .contextMenu {
                    Button("Remove from Sidebar") { preferences.setPinned(category, false, kind: kind) }
                }
                .tag(SidebarItem.category(category, kind))
        }
        .onMove { from, to in
            preferences[keyPath: Preferences.pinnedCategoriesKeyPath(for: kind)].move(fromOffsets: from, toOffset: to)
        }
    }

    private func isCurrent(_ item: SidebarItem) -> Bool {
        !navigation.isSearching && navigation.selection == item
    }
}

/// 13 pt labels; the padding brings medium rows to 38 pt. The symbols take the system's sidebar tint and stay the same
/// outline glyph when selected; the current page's label turns semibold.
private struct SidebarLabel: View {
    let title: String
    let systemImage: String
    let isCurrent: Bool
    var symbolSize: CGFloat = 15
    /// A row of the formulae's side (expert mode): its symbol carries the Terminal badge (`SidebarSymbol`).
    var isFormulaSide = false

    var body: some View {
        Label {
            Text(title)
                .fontWeight(isCurrent ? .semibold : .regular)
                .foregroundStyle(.primary)
        } icon: {
            SidebarSymbol(systemImage: systemImage, size: symbolSize, hasTerminalBadge: isFormulaSide)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.vertical, 5)
    }
}

/// A row's symbol, 15 pt regular (at the list's default weight thin symbols read as disabled) in a 22 × 20 box, so
/// rows are equally tall whatever the symbol's height. In expert mode the formulae's rows carry a Terminal badge at the
/// symbol's lower trailing corner, cut into it with a thin gap like Apple's badged symbols (`folder.badge.gearshape`):
/// the symbol says what the row is, the badge which side. SF Symbols has no Terminal badge, so it is
/// `apple.terminal.fill`, drawn small.
private struct SidebarSymbol: View {
    let systemImage: String
    let size: CGFloat
    let hasTerminalBadge: Bool

    private static let box = CGSize(width: 22, height: 20)
    /// The badge: `apple.terminal.fill` at 8.5 pt bold is 12 × 9 pt. It sits a little past the box's lower
    /// trailing corner, like Apple's badges.
    private static let badgeFrame = CGRect(x: 12.5, y: 12.5, width: 12, height: 9)
    /// The gap cut around the badge, and the corner radius of what is cut.
    private static let gap: CGFloat = 1.6
    private static let holeRadius: CGFloat = 3.2

    var body: some View {
        let symbol = Image(systemName: systemImage)
            .font(.system(size: size, weight: .regular))
            .frame(width: Self.box.width, height: Self.box.height)
        if hasTerminalBadge {
            symbol
                // Cut with a shape, not a blend mode: the sidebar draws its symbols with vibrancy, and a
                // `.destinationOut` mask removed the whole symbol there.
                .mask {
                    Knockout(hole: Self.badgeFrame.insetBy(dx: -Self.gap, dy: -Self.gap), radius: Self.holeRadius)
                        .fill(style: FillStyle(eoFill: true))
                }
                .overlay(alignment: .topLeading) {
                    Image(systemName: "apple.terminal.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .frame(width: Self.badgeFrame.width, height: Self.badgeFrame.height)
                        .offset(x: Self.badgeFrame.minX, y: Self.badgeFrame.minY)
                }
        } else {
            symbol
        }
    }
}

/// Everything around `hole` (and a little past the frame, so a symbol wider than its box isn't cut at its sides).
nonisolated private struct Knockout: Shape {
    let hole: CGRect
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -8, dy: -8))
        path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}

/// Where the source list draws its rows: the selection highlight 10 pt in from the sidebar's edges and 38 pt tall, the
/// symbols from 19.5 to 38 pt from the window edge, the label's first stroke at 47 pt. The foot copies these numbers.
private enum SidebarMetrics {
    /// The highlight's inset from the sidebar's edges.
    static let highlightInset: CGFloat = 10
    /// The logo's box starts where the rows' symbols start: 10 + 9.5 = 19.5 pt from the window edge.
    static let symbolInset: CGFloat = 9.5
    /// As wide as the rows' symbols are drawn. The logo's tile is centered on this column, so its center lines up
    /// with theirs, and reaches a little past it on both sides.
    static let symbolWidth: CGFloat = 18.5
    /// Homebrew's tile: a filled square looks smaller than the rows' open outlines at their size.
    static let logoSize: CGFloat = 22
    /// Symbol box to label: 19.5 + 18.5 + 8 = 46 pt, so the label's first stroke ("H") lands at 47 pt like the rows'.
    static let symbolToLabel: CGFloat = 8
    /// A row's height, the same as the List's medium rows.
    static let rowHeight: CGFloat = 38
}

/// The sidebar's foot in expert mode: Homebrew's logo and name at the same x as the rows' symbols and labels, 38 pt
/// tall like them, drawn like a selected row while its page shows, under a hairline inset 10 pt.
private struct HomebrewSidebarButton: View {
    let isCurrent: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, SidebarMetrics.highlightInset)
            Button(action: action) {
                HStack(spacing: SidebarMetrics.symbolToLabel) {
                    // The tile itself (no app-icon margin), centered on the symbols' column and wider than it.
                    SourceIcon(kind: .homebrew, size: SidebarMetrics.logoSize, fillsFrame: true)
                        .frame(width: SidebarMetrics.symbolWidth, height: 20)
                    Text("Homebrew")
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, SidebarMetrics.symbolInset)
                .frame(height: SidebarMetrics.rowHeight)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(isCurrent ? 0.1 : (isHovering ? 0.05 : 0)))
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, SidebarMetrics.highlightInset)
            .padding(.vertical, Theme.Spacing.s)
            .onHover { isHovering = $0 }
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .help("Package managers, sources, health and storage")
        }
    }
}

/// A sidebar group's heading with room above it, so the groups separate.
private struct SidebarHeading: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .padding(.top, 14)
    }
}

#Preview("Sidebar") {
    NavigationSplitView {
        Sidebar()
    } detail: {
        Color.clear
    }
    .environment(HopperyModel.preview())
    .environment(AppNavigation())
    .frame(width: 900, height: 700)
}
