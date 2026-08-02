//
//  AppLists.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - Row blocks

/// A long list of app rows as plain rows with hairlines between them, in columns when there's room: the same list
/// look as the charts, with no grey container around it.
///
/// - `.ranked`: two columns at most. The list reads down the left column, then the right one (1–10, 11–20), then the
///   next pair; the rank numbers make that order plain. Pairs are built lazily.
/// - `.reading`: for lists without ranks, as many columns as fit. Items run left to right, row by row, so the order
///   is never in doubt.
///
/// With `inPageStack` a `.reading` list is a flat list of rows, each a row of cells: put it directly into the page's
/// lazy stack (`PageScroll`), never into a `VStack`, where every row would be built at once. The page's stack then
/// builds the rows as they come near. A lazy grid inside the page's stack is placed again for every row it makes
/// and measured on every frame, which is costly while scrolling.
///
/// ```swift
/// RowBlocks(entries, order: .ranked, separatorInset: AppListRow.textInset(ranked: true)) { entry in
///     AppListRow(app: entry.app, rank: entry.rank)
/// }
/// ```
struct RowBlocks<Item: Identifiable, Row: View>: View {
    enum Order {
        case ranked
        case reading
    }

    private let items: [Item]
    private let pairs: [BlockPair]
    private let minColumnWidth: CGFloat
    private let order: Order
    private let inPageStack: Bool
    private let separatorInset: CGFloat
    private let row: (Item) -> Row

    @Environment(\.pageContentWidth) private var pageWidth

    /// Rows per column block of a ranked list.
    private static var blockSize: Int { 10 }

    /// - Parameters:
    ///   - items: rows in reading order.
    ///   - minColumnWidth: two columns side by side need at least this width each.
    ///   - order: `.ranked` (down the columns) or `.reading` (across the rows).
    ///   - inPageStack: a `.reading` list as rows for the page's lazy stack (see above).
    ///   - separatorInset: where the hairlines start, usually the row's text (`AppListRow.textInset`).
    ///   - row: builds a row (usually an `AppListRow`).
    init(
        _ items: [Item], minColumnWidth: CGFloat = 380, order: Order = .reading, inPageStack: Bool = false,
        separatorInset: CGFloat, @ViewBuilder row: @escaping (Item) -> Row
    ) {
        // Up to twenty rows split evenly into two columns (twelve: 6 and 6, not 10 and 2); longer lists in blocks of ten.
        let size = items.count <= 2 * Self.blockSize ? max(1, (items.count + 1) / 2) : Self.blockSize
        let blocks = stride(from: 0, to: items.count, by: size).map { start in
            Block(position: start / size, items: Array(items[start..<min(start + size, items.count)]))
        }
        pairs = stride(from: 0, to: blocks.count, by: 2).map { start in
            BlockPair(position: start / 2, blocks: Array(blocks[start..<min(start + 2, blocks.count)]))
        }
        self.items = items
        self.minColumnWidth = minColumnWidth
        self.order = order
        self.inPageStack = inPageStack
        self.separatorInset = separatorInset
        self.row = row
    }

    var body: some View {
        switch order {
        case .ranked:
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(pairs) { pair in
                    // No gap when the two blocks stack in a narrow window: each row ends with its own hairline, so the
                    // list simply runs on, as it does from one pair to the next.
                    ColumnsLayout(
                        minColumnWidth: minColumnWidth, maxColumns: 2, spacing: Theme.Spacing.columnGap, rowSpacing: 0
                    ) {
                        ForEach(pair.blocks) { block in
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(block.items) { item in
                                    cell(item)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
            }
        case .reading where inPageStack:
            // Nothing until the page's width is known (its first layout): rows of a guessed number of cells would
            // be built and thrown away.
            if let pageWidth {
                // As many columns as the grid's adaptive item makes of the same width.
                let gap = Theme.Spacing.columnGap
                let columns = max(1, Int(((pageWidth + gap) / (minColumnWidth + gap)).rounded(.down)))
                ForEach(Self.cellRows(of: items, across: columns)) { cells in
                    cellRow(cells, columns: columns)
                }
            }
        case .reading:
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: minColumnWidth), spacing: Theme.Spacing.columnGap, alignment: .top)],
                alignment: .leading,
                spacing: 0
            ) {
                ForEach(items) { item in
                    cell(item)
                }
            }
        }
    }

    /// The items in rows of `columns`. A row is known by its first item, so it stays the same row while the list
    /// only grows at its end.
    private static func cellRows(of items: [Item], across columns: Int) -> [CellRow] {
        stride(from: 0, to: items.count, by: columns).map { start in
            CellRow(items: Array(items[start..<min(start + columns, items.count)]))
        }
    }

    private struct CellRow: Identifiable {
        let items: [Item]
        var id: Item.ID { items[0].id }
    }

    /// One row of a `.reading` list for the page's lazy stack: its cells side by side.
    private func cellRow(_ cells: CellRow, columns: Int) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.columnGap) {
            ForEach(cells.items) { item in
                cell(item)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // A last row that isn't full keeps the columns' width.
            ForEach(0..<(columns - cells.items.count), id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
        }
    }

    private func cell(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row(item)
                .padding(.vertical, Theme.Spacing.rowPadding)
            Divider()
                .padding(.leading, separatorInset)
        }
    }

    /// Blocks and pairs are positions in the list ("rows 11–20"), so their identity is their position; the rows
    /// inside keep the items' own ids.
    private struct Block: Identifiable {
        let position: Int
        let items: [Item]
        var id: Int { position }
    }

    private struct BlockPair: Identifiable {
        let position: Int
        let blocks: [Block]
        var id: Int { position }
    }
}

// MARK: - App lists

/// Apps as plain rows in reading order (`RowBlocks` of `AppListRow`s), the hairlines starting under the names.
struct AppRows: View {
    private let apps: [CatalogApp]
    private let inPageStack: Bool
    private let detail: (CatalogApp) -> String?

    /// - Parameters:
    ///   - apps: the apps in reading order.
    ///   - inPageStack: the rows are direct children of the page's lazy stack (`RowBlocks`): only where this view
    ///     itself is one, never inside a `VStack`.
    ///   - detail: the line under an app's name; nil keeps the app's subtitle.
    init(_ apps: [CatalogApp], inPageStack: Bool = false, detail: @escaping (CatalogApp) -> String? = { _ in nil }) {
        self.apps = apps
        self.inPageStack = inPageStack
        self.detail = detail
    }

    var body: some View {
        RowBlocks(apps, inPageStack: inPageStack, separatorInset: AppListRow.textInset()) { app in
            AppListRow(app: app, detail: detail(app))
        }
    }
}

/// Every app of a list: rows when they're all command line tools (they have no screenshots), else app cards.
struct AppList: View {
    private let apps: [CatalogApp]
    private let inPageStack: Bool

    /// - Parameters:
    ///   - apps: the apps in reading order.
    ///   - inPageStack: the rows are direct children of the page's lazy stack (`RowBlocks`, `AppCardGrid`): only
    ///     where this view itself is one, never inside a `VStack`.
    init(_ apps: [CatalogApp], inPageStack: Bool = false) {
        self.apps = apps
        self.inPageStack = inPageStack
    }

    var body: some View {
        if apps.allSatisfy(\.isCommandLine) {
            AppRows(apps, inPageStack: inPageStack)
        } else {
            AppCardGrid(apps: apps, inPageStack: inPageStack)
        }
    }
}
