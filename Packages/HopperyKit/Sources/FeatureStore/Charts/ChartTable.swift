//
//  ChartTable.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// The ranked chart as one continuous table: a column header, then one row per app with rank, icon with name and
// subtitle, category, the number and the Get pill, separated by hairlines. Rows in scrolling lists track no hover.

// MARK: - Table

/// What the number column of a chart shows.
enum ChartMetric: Hashable {
    /// Downloads in the chosen period (Homebrew's install counts).
    case installs(ChartPeriod)
    /// Trending in expert mode: how much the app's share of installs grew this month.
    case growth
    /// No number column: Trending outside expert mode. It is ordered by growth, so this month's downloads beside the
    /// rank would jump up and down and make the order look broken.
    case none

    var title: String {
        switch self {
        case .installs: String(localized: "Downloads", bundle: #bundle, comment: "A chart’s column heading.")
        case .growth: String(localized: "Growth", bundle: #bundle, comment: "A chart’s column heading.")
        case .none: ""
        }
    }

    var help: String {
        switch self {
        case .installs(let period): period.downloadsHelp
        case .growth:
            String(localized: "How much more often than usual it’s been installed this month. The order also takes the number of installs into account.",
                   bundle: #bundle)
        case .none: ""
        }
    }
}

/// The column header and the rows of a chart. Its body is a flat list of views, so inside the page's `LazyVStack`
/// every row is its own lazy child and is built only when it scrolls near the window.
struct ChartTable: View {
    let entries: [ChartEntry]
    let metric: ChartMetric

    var body: some View {
        ChartColumnHeader(metric: metric)
        ForEach(entries) { entry in
            ChartRow(entry: entry, metric: metric, showsSeparator: entry.rank < entries.count)
        }
    }
}

/// Sizes shared by the header and the rows, so their columns line up.
private enum ChartTableMetrics {
    static let iconSize = Theme.IconSize.ranked
    static let iconSpacing = Theme.Spacing.m
    static let rowPadding = Theme.Spacing.rowPadding
    /// Separators start under the app name, like the App Store's lists.
    static var separatorInset: CGFloat {
        ChartColumnsLayout.rankWidth + ChartColumnsLayout.spacing + iconSize + iconSpacing
    }
}

// MARK: - Header

private struct ChartColumnHeader: View {
    let metric: ChartMetric

    var body: some View {
        VStack(spacing: 0) {
            ChartColumnsLayout(showsMetric: metric != .none) {
                label("#")
                label(String(localized: "Name", bundle: #bundle, comment: "A chart’s column heading."))
                label(String(localized: "Category", bundle: #bundle, comment: "A chart’s column heading."))
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
                if metric == .none {
                    Color.clear.frame(width: 0, height: 0)
                } else {
                    label(metric.title)
                        .help(metric.help)
                }
                Color.clear
                    .frame(width: 0, height: 0)
            }
            .padding(.vertical, Theme.Spacing.s)
            Divider()
        }
        .accessibilityHidden(true)
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.brewTextSecondary)
            .lineLimit(1)
    }
}

// MARK: - Row

/// One ranked app. The whole row opens the product page (a link layer behind the cells, which pass clicks through);
/// the Get pill on top stays its own button.
private struct ChartRow: View {
    let entry: ChartEntry
    let metric: ChartMetric
    let showsSeparator: Bool

    var body: some View {
        let app = entry.app
        VStack(spacing: 0) {
            ChartColumnsLayout(showsMetric: metric != .none) {
                Text(verbatim: "\(entry.rank)")
                    .font(Theme.Typography.rank)
                    .foregroundStyle(.brewTextTertiary)
                    .lineLimit(1)
                    .cell()
                nameCell(app)
                    .cell()
                Text(app.category?.title ?? "—")
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewTextSecondary)
                    .lineLimit(1)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .cell()
                metricCell
                    .cell()
                GetButton(app: app)
            }
            .padding(.vertical, ChartTableMetrics.rowPadding)
            .background {
                NavigationLink(value: app.id) {
                    Color.clear.contentShape(.rect)
                }
                // Not a system button: see `RowLinkStyle`.
                .rowLinkStyle()
                .accessibilityLabel(accessibilityLabel)
                .accessibilityHint(localized("Shows details"))
            }

            if showsSeparator {
                Divider()
                    .padding(.leading, ChartTableMetrics.separatorInset)
            }
        }
        .appContextMenu(entry.app)
    }

    private func nameCell(_ app: CatalogApp) -> some View {
        HStack(spacing: ChartTableMetrics.iconSpacing) {
            AppIconView(app: app, size: ChartTableMetrics.iconSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .rowTitle()
                    .lineLimit(1)
                if let line = app.displaySubtitle {
                    Text(line)
                        .secondaryText()
                        .lineLimit(1)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var metricCell: some View {
        switch metric {
        case .installs:
            Text(Formatters.count(entry.count))
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.brewTextPrimary)
                .lineLimit(1)
        case .growth:
            // Expert mode only. The rank weighs growth by how many people install the app, so growth alone would
            // read as out of order: the downloads under it show the other half.
            VStack(alignment: .trailing, spacing: 1) {
                Text(entry.growth.map(Formatters.growth) ?? "—")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.brewTextPrimary)
                Text(downloads)
                    .captionText()
                    .monospacedDigit()
            }
            .lineLimit(1)
        case .none:
            Color.clear.frame(width: 0, height: 0)
        }
    }

    /// "24,310 downloads".
    private var downloads: String {
        String(localized: "\(entry.count) downloads", bundle: #bundle, locale: Formatters.locale)
    }

    /// "1, Firefox, Browsers, 24,310 downloads": the cells are hidden from VoiceOver, the link reads the row. Growth
    /// is mentioned only where it is shown (expert mode's Trending), the downloads only where their column is.
    private var accessibilityLabel: String {
        var parts = ["\(entry.rank)", entry.app.name]
        if let category = entry.app.category {
            parts.append(category.title)
        }
        if metric == .growth, let growth = entry.growth {
            parts.append(String(localized: "\(Formatters.growth(growth)) this month", bundle: #bundle,
                                comment: "A chart’s growth figure such as “+80%”, for VoiceOver."))
        }
        if metric != .none {
            parts.append(downloads)
        }
        return parts.joined(separator: ", ")
    }
}

extension View {
    /// A cell of a chart row: clicks fall through to the row's link, VoiceOver reads the row instead.
    fileprivate func cell() -> some View {
        allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Columns

/// The chart's five columns (rank, name, category, number, action), decided from the offered width in one pass. A
/// category under `minimumCategoryWidth` collapses, and so does the number without `showsMetric`. The category cell
/// must clip (`frame(minWidth: 0, …)` + `clipped()`) so a collapsed column draws nothing.
private struct ChartColumnsLayout: Layout {
    var showsMetric = true
    static let rankWidth: CGFloat = 28
    static let spacing = Theme.Spacing.l
    private static let metricWidth: CGFloat = 104
    private static let actionWidth: CGFloat = 92
    private static let minimumCategoryWidth: CGFloat = 120
    /// Width of the ideal size, when the container doesn't propose one.
    private static let idealWidth: CGFloat = 720
    private static let categoryShare: CGFloat = 1.4 / 4.0

    /// Column widths for a row width; a collapsed category column or a hidden number is 0 and drops its spacing.
    private func columnWidths(for width: CGFloat) -> [CGFloat] {
        let metric = showsMetric ? Self.metricWidth : 0
        let fixed = Self.rankWidth + metric + Self.actionWidth
        // Gaps between rank, name, action and (when shown) the number; the category adds one more.
        let fixedGaps: CGFloat = showsMetric ? 3 : 2
        let flexible = width - fixed - (fixedGaps + 1) * Self.spacing
        let category = (flexible * Self.categoryShare).rounded(.down)
        if category >= Self.minimumCategoryWidth {
            return [Self.rankWidth, flexible - category, category, metric, Self.actionWidth]
        }
        let name = max(width - fixed - fixedGaps * Self.spacing, 0)
        return [Self.rankWidth, name, 0, metric, Self.actionWidth]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.idealWidth
        let widths = columnWidths(for: width)
        var height: CGFloat = 0
        for (index, subview) in subviews.enumerated() where index < widths.count {
            height = max(height, subview.sizeThatFits(ProposedViewSize(width: widths[index], height: nil)).height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = columnWidths(for: bounds.width)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            guard index < widths.count else {
                subview.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .zero)
                continue
            }
            let width = widths[index]
            // The number and the action are right-aligned, everything else left-aligned.
            let trailing = index >= 3
            subview.place(
                at: CGPoint(x: trailing ? x + width : x, y: bounds.midY),
                anchor: trailing ? .trailing : .leading,
                proposal: ProposedViewSize(width: width, height: nil)
            )
            if width > 0 { x += width + Self.spacing }
        }
    }
}
