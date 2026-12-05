//
//  ChartListView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// One chart on its own page ("See All" on Discover and Charts): Top Apps (Top Casks and Top Formulae in expert
/// mode) or Trending. Top charts have the period control (30 Days | 90 Days | Year) in the control row under the
/// title. Trending compares this month with the past year, so it has no period.
struct ChartListView: View {
    private let kind: ChartKind

    @EnvironmentModel private var model
    @State private var period: ChartPeriod

    /// - Parameter period: the period the page opens at; the period control changes it.
    init(kind: ChartKind, period: ChartPeriod = .days30) {
        self.kind = kind
        _period = State(initialValue: period)
    }

    var body: some View {
        let isHidden = kind == .topFormulae && !model.preferences.showCommandLineTools
        let title = kind.title(expert: model.preferences.expertMode)
        CatalogGate(title: title) {
            ChartPage(
                title: title,
                subtitle: kind == .trending
                    ? String(localized: "Apps installed more often than usual this month", bundle: #bundle) : nil,
                kind: kind,
                period: $period,
                showsPeriodControl: kind.supportsPeriods && !isHidden
            )
        }
    }
}

// MARK: - Page

/// The scrolling chart page: the title (and Trending's subtitle), the period control under it for top charts, then
/// the ranked table, in one lazy stack with the page margins. The ranking is built once per catalog version, chart
/// and period.
private struct ChartPage: View {
    let title: String
    let subtitle: String?
    let kind: ChartKind
    @Binding var period: ChartPeriod
    let showsPeriodControl: Bool

    @EnvironmentModel private var model
    @State private var ranking = Memo<ChartQuery, [ChartEntry]>()

    /// How many places a chart lists.
    private static let limit = 100

    var body: some View {
        let shownPeriod = kind.supportsPeriods ? period : .days30
        let query = ChartQuery(stamp: CatalogStamp(model), kind: kind, period: shownPeriod)
        let entries = ranking(query) {
            model.chartRanking(kind, period: shownPeriod, limit: Self.limit)
        }

        if showsPeriodControl {
            StorePage(title: title, subtitle: subtitle, controls: {
                ControlRow {
                    ChipTabs(String(localized: "Period", bundle: #bundle), selection: $period,
                             options: ChartPeriod.allCases) { $0.title }
                }
            }, content: {
                content(entries, period: shownPeriod)
            })
        } else {
            StorePage(title: title, subtitle: subtitle) {
                content(entries, period: shownPeriod)
            }
        }
    }

    /// The fallback note, then the table or the empty state, as direct children of the page's lazy stack.
    @ViewBuilder
    private func content(_ entries: [ChartEntry], period: ChartPeriod) -> some View {
        PeriodFallbackNote(kind: kind, requested: period)
        if entries.isEmpty {
            ChartEmptyState(kind: kind, period: period)
                .padding(.top, Theme.Spacing.xxl)
        } else {
            ChartTable(entries: entries, metric: metric(period: period))
        }
    }

    /// Trending is ordered by growth, which only expert mode shows; everyone else sees no number, since this month's
    /// downloads beside a growth ranking make the order look broken.
    private func metric(period: ChartPeriod) -> ChartMetric {
        if kind == .trending {
            return model.preferences.expertMode ? .growth : .none
        }
        return .installs(period)
    }
}

/// Keys a cached chart ranking: a `ChartPage`'s, or one period column's on Charts.
struct ChartQuery: Equatable {
    let stamp: CatalogStamp
    let kind: ChartKind
    let period: ChartPeriod
}

extension ChartKind {
    /// Trending compares this month with the past year, so it has no period choice.
    var supportsPeriods: Bool { self != .trending }
}

extension HopperyModel {
    /// A chart ranked 1…n without gaps: `chart(_:period:limit:allowsFallback:)` with apps that two analytics rows
    /// resolve to (renamed casks) listed once.
    func chartRanking(_ kind: ChartKind, period: ChartPeriod, limit: Int, allowsFallback: Bool = true) -> [ChartEntry] {
        // The top entries are enough, with room for duplicates.
        let candidates = chart(kind, period: period, limit: limit * 2, allowsFallback: allowsFallback)
        var seen = Set<AppID>()
        var result: [ChartEntry] = []
        result.reserveCapacity(min(limit, candidates.count))
        for entry in candidates {
            guard seen.insert(entry.app.id).inserted else { continue }
            result.append(ChartEntry(app: entry.app, rank: result.count + 1, count: entry.count, growth: entry.growth))
            if result.count >= limit { break }
        }
        return result
    }
}

// MARK: - Notes and empty states

/// Shown only when the requested period's statistics didn't load and the list falls back to the past 30 days.
private struct PeriodFallbackNote: View {
    let kind: ChartKind
    let requested: ChartPeriod

    @EnvironmentModel private var model

    var body: some View {
        if isFallingBack, let note {
            Label(note, systemImage: "info.circle")
                .secondaryText()
                .padding(.bottom, Theme.Spacing.m)
        }
    }

    private var note: String? {
        switch requested {
        case .days30: nil
        case .days90:
            String(localized: "The past 90 days couldn’t be loaded. This shows the past 30 days.", bundle: #bundle)
        case .days365:
            String(localized: "The past year couldn’t be loaded. This shows the past 30 days.", bundle: #bundle)
        }
    }

    /// `chart(_:period:)` falls back to 30 days when the requested table is missing from the snapshot.
    private var isFallingBack: Bool {
        guard requested != .days30, model.snapshot.analytics[kind]?[requested] == nil else { return false }
        return !model.chart(kind, period: requested, limit: 1).isEmpty
    }
}

/// Why a chart has nothing to rank, with what can be done about it. Used by a chart's page and by Charts (one for the
/// page, or in the column of a period whose statistics didn't load).
struct ChartEmptyState: View {
    let kind: ChartKind
    let period: ChartPeriod

    @EnvironmentModel private var model

    var body: some View {
        // The statistics loaded, but nothing is ranked yet.
        let hasStatistics = model.snapshot.analytics[kind]?[period]?.isEmpty == false
        Group {
            if kind == .topFormulae && !model.preferences.showCommandLineTools {
                ExpertModeRequiredState(String(
                    localized: "This chart ranks command line tools, which are part of expert mode.", bundle: #bundle
                ))
            } else if kind == .topFormulae && model.isLoadingFormulae {
                // Expert mode was just turned on; the formulae's statistics arrive with their index.
                FormulaeLoading()
            } else if hasStatistics {
                // A setting changed (zerobrew turned on or off); the catalog is being merged again. Homebrew, which
                // offers everything ranked here, is always on.
                LoadingStateView(layout: .list(rows: 6))
            } else {
                ErrorStateView(title: String(localized: "Couldn’t Load Charts", bundle: #bundle),
                               message: failureMessage) {
                    await model.refreshCatalog(policy: .reload)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Names the period when only that period's statistics are missing (a column on Charts).
    private var failureMessage: String {
        let others = ChartPeriod.allCases.filter { $0 != period }
        let othersLoaded = kind.supportsPeriods && others.contains { model.snapshot.analytics[kind]?[$0] != nil }
        guard othersLoaded else {
            return String(localized: "Check your internet connection and try again.", bundle: #bundle)
        }
        return switch period {
        case .days30:
            String(localized: "The past 30 days couldn’t be loaded. Check your internet connection and try again.",
                   bundle: #bundle)
        case .days90:
            String(localized: "The past 90 days couldn’t be loaded. Check your internet connection and try again.",
                   bundle: #bundle)
        case .days365:
            String(localized: "The past year couldn’t be loaded. Check your internet connection and try again.",
                   bundle: #bundle)
        }
    }
}

// MARK: - Previews

#Preview("Chart list, Top Apps") {
    NavigationStack {
        ChartListView(kind: .topCasks)
    }
    .frame(width: 1000, height: 600)
    .environment(HopperyModel.preview())
}

#Preview("Chart list, Trending") {
    NavigationStack {
        ChartListView(kind: .trending)
    }
    .frame(width: 1000, height: 600)
    .environment(HopperyModel.preview())
}

#Preview("Chart list, Trending, expert, dark") {
    NavigationStack {
        ChartListView(kind: .trending)
    }
    .frame(width: 1000, height: 600)
    .environment(HopperyModel.preview(expertMode: true))
    .preferredColorScheme(.dark)
}

#Preview("Chart list, formulae outside expert mode") {
    NavigationStack {
        ChartListView(kind: .topFormulae)
    }
    .frame(width: 900, height: 600)
    .environment(HopperyModel.preview())
}
