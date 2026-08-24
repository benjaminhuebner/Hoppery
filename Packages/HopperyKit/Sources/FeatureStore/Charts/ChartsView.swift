//
//  ChartsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The top chart of one side of the store from Homebrew's public install statistics: the three periods side by side,
/// Past 30 Days | Past 90 Days | Past Year, each its own ranked column of the top ten. "See All" opens the full chart.
/// The three columns stay down to the window's minimum width: narrow windows get compact rows instead of losing a
/// column.
///
/// Outside expert mode there is one such page, "Charts", for the apps; expert mode has "Cask Charts" and "Formula
/// Charts".
///
/// A column shows its own period or says it couldn't be loaded, never another period's ranking under its heading.
/// When no period has anything to rank, the page shows one empty state instead of three.
public struct ChartsView: View {
    private let kind: PackageKind

    @EnvironmentModel private var model

    /// - Parameter kind: which side's chart: the apps' ("casks" in expert mode) or the command line tools'
    ///   ("formulae").
    public init(kind: PackageKind = .cask) {
        self.kind = kind
    }

    public var body: some View {
        let expert = model.preferences.expertMode
        let title = SidebarItem.charts(kind).title(expert: expert)
        CatalogGate(title: title) {
            StorePage(title: title, subtitle: "The \(kind.noun(expert: expert).plural) people download most") {
                PeriodColumns(chart: .top(kind))
            }
        }
    }
}

/// The three period columns, or one empty state when none of them has anything to rank. The rows track no hover:
/// hover regions on scrolling rows are costly.
private struct PeriodColumns: View {
    let chart: ChartKind

    @EnvironmentModel private var model
    @State private var rankings = Memo<CatalogStamp, [ChartPeriod: [ChartEntry]]>()
    @State private var metrics = ChartColumnMetrics.regular

    /// Places per column; "See All" shows the full hundred.
    static let limit = 10

    var body: some View {
        let byPeriod = rankings(CatalogStamp(model)) {
            Dictionary(uniqueKeysWithValues: ChartPeriod.allCases.map { period in
                // No fallback to 30 days: the column is headed with its period.
                (period, model.chartRanking(chart, period: period, limit: Self.limit, allowsFallback: false))
            })
        }
        Group {
            if ChartPeriod.allCases.allSatisfy({ byPeriod[$0]?.isEmpty ?? true }) {
                ChartEmptyState(kind: chart, period: .days30)
                    .padding(.top, Theme.Spacing.xxl)
            } else if metrics.isStacked {
                VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
                    columns(byPeriod)
                }
            } else {
                HStack(alignment: .top, spacing: metrics.columnGap) {
                    columns(byPeriod)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: ChartColumnMetrics.self) { proxy in
            ChartColumnMetrics.forContentWidth(proxy.size.width)
        } action: { metrics = $0 }
    }

    private func columns(_ byPeriod: [ChartPeriod: [ChartEntry]]) -> some View {
        ForEach(ChartPeriod.allCases) { period in
            // Equally flexible, so the three columns are equally wide whatever they hold.
            PeriodColumn(chart: chart, period: period, entries: byPeriod[period] ?? [], metrics: metrics)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// One period's ranking: the period as the column title with "See All", then the top ten. A period whose
/// statistics didn't load says so in its column (with Try Again).
private struct PeriodColumn: View {
    let chart: ChartKind
    let period: ChartPeriod
    let entries: [ChartEntry]
    let metrics: ChartColumnMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text(period.spanTitle)
                    .sectionTitle()
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !entries.isEmpty {
                    SeeAllLink(route: .chart(chart, period: period))
                        .accessibilityLabel("See All, \(period.spanTitle)")
                }
            }
            .padding(.bottom, Theme.Spacing.titleGap)
            if entries.isEmpty {
                ChartEmptyState(kind: chart, period: period)
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    PeriodRow(entry: entry, metrics: metrics)
                    if index < entries.count - 1 {
                        Divider().padding(.leading, metrics.separatorInset)
                    }
                }
            }
        }
    }
}

/// Sizes of the three period columns, chosen from the content width. Regular (about 286 pt a column in the default
/// window): a 48 pt icon and the Get pill leave the name two lines. Compact (about 200 pt at the window's minimum):
/// a smaller icon, tighter gaps and no Get pill (the row and its menu still get the app), so the name keeps two
/// lines and the count its unit ("54.5K downloads").
nonisolated private struct ChartColumnMetrics: Equatable, Sendable {
    let columnGap: CGFloat
    let spacing: CGFloat
    let rankWidth: CGFloat
    let iconSize: CGFloat
    let rowPadding: CGFloat
    /// The columns one under the other: only for a content width no window reaches (the sidebar is fixed).
    var isStacked = false
    /// Compact rows: no Get pill, so the name and count keep their room.
    var isCompact: Bool { iconSize < Theme.IconSize.ranked }

    /// Separators start under the app name, like the full chart's.
    var separatorInset: CGFloat { rankWidth + spacing + iconSize + spacing }

    static let regular = ChartColumnMetrics(
        columnGap: Theme.Spacing.columnGap, spacing: Theme.Spacing.m, rankWidth: 22,
        iconSize: Theme.IconSize.ranked, rowPadding: Theme.Spacing.rowPadding
    )
    // Rank 20 (not 18): "10" in 14 pt semibold digits is 19 pt wide.
    static let compact = ChartColumnMetrics(
        columnGap: Theme.Spacing.itemGap, spacing: Theme.Spacing.s, rankWidth: 20,
        iconSize: Theme.IconSize.row, rowPadding: Theme.Spacing.s
    )

    /// A regular column needs about 270 pt (so from about 1170 pt of window); narrower windows get compact rows.
    static func forContentWidth(_ width: CGFloat) -> ChartColumnMetrics {
        if width < 540 {
            var stacked = regular
            stacked.isStacked = true
            return stacked
        }
        return (width - 2 * regular.columnGap) / 3 >= 270 ? .regular : .compact
    }
}

/// One ranked app in a period column: rank, icon, the name on up to two lines over "55.4K downloads", the Get pill
/// (not in compact rows). The whole row opens the product page (a link layer behind it); the pill stays its own
/// button.
private struct PeriodRow: View {
    let entry: ChartEntry
    let metrics: ChartColumnMetrics

    var body: some View {
        HStack(spacing: metrics.spacing) {
            HStack(spacing: metrics.spacing) {
                // "10" never wraps onto two lines ("1 / 0" at 940 pt): one line at its own width.
                Text(verbatim: "\(entry.rank)")
                    .font(Theme.Typography.rank)
                    .foregroundStyle(.brewTextTertiary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: metrics.rankWidth, alignment: .leading)
                AppIconView(app: entry.app, size: metrics.iconSize)
                VStack(alignment: .leading, spacing: 1) {
                    // Two lines fit beside the 48 pt icon with the count under them, so the row doesn't grow.
                    Text(entry.app.name)
                        .rowTitle()
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(downloads)
                        .secondaryText()
                        .lineLimit(1)
                }
                // The text takes all the width up to the pill (a spacer beside it would split the room).
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .allowsHitTesting(false)
            if !metrics.isCompact {
                GetButton(app: entry.app)
            }
        }
        .padding(.vertical, metrics.rowPadding)
        // No content shape on the row itself: it would catch the click in front of the link behind it.
        .background {
            NavigationLink(value: entry.app.id) { Color.clear.contentShape(.rect) }
                // Not a system button: see `RowLinkStyle`.
                .rowLinkStyle()
                .accessibilityLabel("\(entry.rank), \(entry.app.name), \(downloads)")
                .accessibilityHint("Shows details")
        }
        .appContextMenu(entry.app)
    }

    /// "55.4K downloads".
    private var downloads: String {
        Formatters.compactCount(entry.count) + (entry.count == 1 ? " download" : " downloads")
    }
}

// MARK: - Period wording

extension ChartPeriod {
    /// The period in a sentence: "past 30 days", "past 90 days", "past year".
    var span: String {
        switch self {
        case .days30: "past 30 days"
        case .days90: "past 90 days"
        case .days365: "past year"
        }
    }

    /// The period as a heading: "Past 30 Days", "Past 90 Days", "Past Year". (`title`, "30 Days | 90 Days | Year",
    /// labels the segments of the period control.)
    var spanTitle: String {
        switch self {
        case .days30: "Past 30 Days"
        case .days90: "Past 90 Days"
        case .days365: "Past Year"
        }
    }
}

// MARK: - Previews

#Preview("Charts") {
    NavigationStack {
        ChartsView()
    }
    .frame(width: 1100, height: 820)
    .environment(HopperyModel.preview())
}

#Preview("Charts at the window's minimum") {
    NavigationStack {
        ChartsView()
    }
    .frame(width: 720, height: 820)
    .environment(HopperyModel.preview())
}

#Preview("Formula Charts, dark") {
    NavigationStack {
        ChartsView(kind: .formula)
    }
    .frame(width: 760, height: 820)
    .environment(HopperyModel.preview(expertMode: true))
    .preferredColorScheme(.dark)
}
