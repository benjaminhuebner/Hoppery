//
//  AppListRow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.07.26.
//

import BrewCore
import SwiftUI

// MARK: - App list row

/// A compact app row: optional rank, the icon, the name over one secondary line and an optional caption, then the
/// small Get pill. Icon and text open the product page. No hover background.
///
/// ```swift
/// AppListRow(app: app)
/// AppListRow(app: entry.app, rank: entry.rank)
/// AppListRow(app: app, detail: "1.3.1 → 1.4.2")
/// ```
public struct AppListRow: View {
    private let app: CatalogApp
    private let rank: Int?
    private let detail: String?
    private let note: String?
    private let iconSize: CGFloat?

    /// - Parameters:
    ///   - rank: chart position, shown before the icon.
    ///   - detail: overrides the secondary line (default `app.displaySubtitle`).
    ///   - note: a quiet third line (why the app is in this list: "Added yesterday").
    ///   - iconSize: the icon's frame where a page shows its rows larger; nil is the rows' own.
    public init(app: CatalogApp, rank: Int? = nil, detail: String? = nil, note: String? = nil, iconSize: CGFloat? = nil) {
        self.app = app
        self.rank = rank
        self.detail = detail
        self.note = note
        self.iconSize = iconSize
    }

    /// How far the row's text starts from its leading edge: where a list's hairlines begin.
    public static func textInset(ranked: Bool = false, iconSize: CGFloat? = nil) -> CGFloat {
        ranked
            ? 20 + Theme.Spacing.m + (iconSize ?? Theme.IconSize.ranked) + Theme.Spacing.m
            : (iconSize ?? Theme.IconSize.listCard) + Theme.Spacing.m
    }

    public var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            NavigationLink(value: app.id) {
                HStack(spacing: Theme.Spacing.m) {
                    if let rank {
                        Text(verbatim: "\(rank)")
                            .font(Theme.Typography.rank)
                            .monospacedDigit()
                            .foregroundStyle(.brewTextTertiary)
                            .frame(minWidth: rank >= 100 ? 30 : 20, alignment: .leading)
                    }
                    AppIconView(app: app, size: iconSize ?? (rank == nil ? Theme.IconSize.listCard : Theme.IconSize.ranked))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .rowTitle()
                            .lineLimit(1)
                        if let line = detail ?? app.displaySubtitle {
                            Text(line)
                                .secondaryText()
                                .lineLimit(1)
                        }
                        if let note {
                            Text(note)
                                .captionText()
                                .lineLimit(1)
                        }
                    }
                    // The outer stack's spacing is the whole gap before the pill.
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            // Not `.plain`: see `RowLinkStyle`.
            .rowLinkStyle()
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows details")

            GetButton(app: app)
        }
        .appContextMenu(app)
    }
}

// MARK: - List card

/// A titled group of rows (Trending, Recently Updated): the section title with an optional "See All" over rows
/// `Theme.Spacing.rowGap` apart. No box, no separators.
///
/// ```swift
/// ListCard("Trending", seeAll: .chart(.trending)) {
///     ForEach(entries) { entry in
///         AppListRow(app: entry.app, rank: entry.rank)
///     }
/// }
/// ```
public struct ListCard<Rows: View>: View {
    private let title: String
    private let seeAll: StoreRoute?
    private let rows: Rows

    public init(_ title: String, seeAll: StoreRoute? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.seeAll = seeAll
        self.rows = rows()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).sectionTitle()
                Spacer(minLength: Theme.Spacing.m)
                SeeAllLink(route: seeAll)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.rowGap) {
                rows
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

#Preview("List card") {
    let model = HopperyModel.preview()
    return BrewPreviewPair {
        ListCard("Trending", seeAll: .chart(.trending)) {
            ForEach(["orbstack", "ghostty", "maccy", "rectangle"], id: \.self) { token in
                AppListRow(app: SampleData.app(token))
            }
        }
        .frame(width: 360)
    }
    .frame(width: 860, height: 360)
    .environment(model)
}
