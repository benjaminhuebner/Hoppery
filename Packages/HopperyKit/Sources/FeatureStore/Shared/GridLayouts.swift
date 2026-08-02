//
//  GridLayouts.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.08.26.
//

import SwiftUI

// MARK: - Columns

/// Equal-width columns filling the offered width: as many `minColumnWidth` columns as fit, up to `maxColumns`. The
/// count is decided in the same layout pass, so a page never lays out at width 0 and jumps. Each row is as tall as its
/// tallest item, and every item is offered that height, so flexible cards in a row end on the same line.
///
/// ```swift
/// ColumnsLayout(minColumnWidth: 380, maxColumns: 2, spacing: Theme.Spacing.columnGap, rowSpacing: 0) {
///     ForEach(blocks) { block in
///         RankedBlock(block)
///     }
/// }
/// ```
struct ColumnsLayout: Layout {
    /// The narrowest a column may get. Also the column width of the layout's ideal size.
    var minColumnWidth: CGFloat
    var maxColumns: Int
    /// The gap between columns.
    var spacing: CGFloat
    /// The gap between rows.
    var rowSpacing: CGFloat

    struct Cache {
        var width: CGFloat?
        var columns = 1
        var columnWidth: CGFloat = 0
        var rowHeights: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let metrics = metrics(for: proposal.width, subviews: subviews, cache: &cache)
        let height = metrics.rowHeights.reduce(0, +) + CGFloat(max(metrics.rowHeights.count - 1, 0)) * rowSpacing
        let width = CGFloat(metrics.columns) * metrics.columnWidth + CGFloat(metrics.columns - 1) * spacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let metrics = metrics(for: bounds.width, subviews: subviews, cache: &cache)
        var y = bounds.minY
        for (row, height) in metrics.rowHeights.enumerated() {
            for column in 0..<metrics.columns {
                let index = row * metrics.columns + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (metrics.columnWidth + spacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: metrics.columnWidth, height: height)
                )
            }
            y += height + rowSpacing
        }
    }

    /// The column count for a width (nil: the ideal size).
    private func columnCount(for width: CGFloat?, itemCount: Int) -> Int {
        let count: Int
        if let width {
            count = Int(((width + spacing) / (minColumnWidth + spacing)).rounded(.down))
        } else {
            count = maxColumns == .max ? itemCount : maxColumns
        }
        return min(max(count, 1), maxColumns)
    }

    private func metrics(for width: CGFloat?, subviews: Subviews, cache: inout Cache) -> Cache {
        let usable = width.map { $0.isFinite ? max($0, 0) : nil } ?? nil
        if let cached = cache.width, cached == usable ?? -1 { return cache }
        let columns = columnCount(for: usable, itemCount: subviews.count)
        let columnWidth = usable.map { max(($0 - CGFloat(columns - 1) * spacing) / CGFloat(columns), 0) } ?? minColumnWidth
        var rowHeights: [CGFloat] = []
        var start = 0
        while start < subviews.count {
            let end = min(start + columns, subviews.count)
            let height = subviews[start..<end]
                .map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
                .max() ?? 0
            rowHeights.append(height)
            start = end
        }
        cache = Cache(width: usable ?? -1, columns: columns, columnWidth: columnWidth, rowHeights: rowHeights)
        return cache
    }
}
