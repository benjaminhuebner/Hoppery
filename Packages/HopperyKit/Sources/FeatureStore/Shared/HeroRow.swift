//
//  HeroRow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 21.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// Store-specific arrangements of BrewDesign components. Each keeps its final size from the first frame: while data
// or images load, a placeholder of the same shape holds the space and the real content crossfades in.

// MARK: - Layout

/// The top of a store page: the hero (about two thirds of the width) beside a panel that ends level with the hero
/// block, at the page-dot line. Below `sideBySideWidth` the panel moves under the hero.
///
/// The first subview is the hero, the optional second the panel. The panel is offered the hero's whole height (card
/// plus page-dot footer), so a panel built with `ViewThatFits(in: .vertical)` can choose how many rows fit.
struct HeroRowLayout: Layout {
    /// Width over height of the hero card: the carousel's pages, the icon card and their placeholder.
    static let aspectRatio: CGFloat = 16.0 / 7
    /// The hero's share of the width beside the panel.
    private static let heroFraction: CGFloat = 0.655
    private static let sideBySideWidth: CGFloat = 860
    private static let spacing = Theme.Spacing.itemGap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1000, height: 0)).width
        let frames = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard let hero = subviews.first else { return [] }
        guard subviews.count > 1 else {
            let height = hero.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            return [CGRect(x: 0, y: 0, width: width, height: height)]
        }
        let panel = subviews[1]
        let spacing = Self.spacing
        if width >= Self.sideBySideWidth {
            let heroWidth = ((width - spacing) * Self.heroFraction).rounded()
            let panelWidth = width - spacing - heroWidth
            let cardHeight = (heroWidth / Self.aspectRatio).rounded()
            let heroHeight = hero.sizeThatFits(ProposedViewSize(width: heroWidth, height: nil)).height
            // The panel chooses its rows for the hero's height; if even its smallest form is taller, it keeps it.
            let offered = cardHeight + HeroSlot.footerHeight
            let panelHeight = max(offered, panel.sizeThatFits(ProposedViewSize(width: panelWidth, height: offered)).height)
            return [
                CGRect(x: 0, y: 0, width: heroWidth, height: heroHeight),
                CGRect(x: heroWidth + spacing, y: 0, width: panelWidth, height: panelHeight),
            ]
        }
        let heroHeight = hero.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let panelHeight = panel.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        // The hero's footer already holds the page dots, so the panel follows with a small gap.
        let panelY = heroHeight + Theme.Spacing.m
        return [
            CGRect(x: 0, y: 0, width: width, height: heroHeight),
            CGRect(x: 0, y: panelY, width: width, height: panelHeight),
        ]
    }
}

// MARK: - Hero slot

/// The hero area of a page: a quiet placeholder while featured apps are looked up, then the carousel of real
/// screenshots, or the icon card when no app has a landscape screenshot. Always the same height (card plus the
/// page-dot footer), so nothing below it moves.
struct HeroSlot: View {
    /// Room under the card for `HeroCarousel`'s page dots: 14 pt gap + 16 pt dots row. Nonisolated for
    /// `HeroRowLayout`.
    nonisolated static let footerHeight: CGFloat = 30

    let state: HeroLoader.State

    var body: some View {
        ZStack(alignment: .top) {
            switch state {
            case .loading:
                SkeletonShape(radius: Theme.Radius.hero)
                    .aspectRatio(HeroRowLayout.aspectRatio, contentMode: .fit)
                    .padding(.bottom, Self.footerHeight)
                    .transition(.opacity)
                    .accessibilityLabel("Loading featured apps…")
            case .carousel(let items):
                // One page has no dots; its footer stays empty so the height doesn't change when pages are added.
                HeroCarousel(items: items, aspectRatio: HeroRowLayout.aspectRatio)
                    .padding(.bottom, items.count > 1 ? 0 : Self.footerHeight)
                    .transition(.opacity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Featured")
            case .fallback(let app):
                IconHeroCard(app: app)
                    .padding(.bottom, Self.footerHeight)
                    .transition(.opacity)
            case .empty:
                // No candidates; pages show the hero row only with apps, so this only holds the space.
                Color.clear
                    .aspectRatio(HeroRowLayout.aspectRatio, contentMode: .fit)
                    .padding(.bottom, Self.footerHeight)
            }
        }
        .arrivalAnimation(value: state.phase)
    }
}

/// The hero for an app without a landscape screenshot: its icon, the name, one or two lines of what it does and the
/// Get pill, in a hero card's frame. The card opens the product page.
private struct IconHeroCard: View {
    let app: CatalogApp

    var body: some View {
        Color.clear
            .aspectRatio(HeroRowLayout.aspectRatio, contentMode: .fit)
            .overlay(alignment: .leading) {
                HStack(spacing: 28) {
                    AppIconView(app: app, size: Theme.IconSize.card)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 6) {
                        Group {
                            Text(app.name)
                                .font(Theme.Typography.heroTitle)
                                .foregroundStyle(.brewTextPrimary)
                                .lineLimit(1)
                            if let line = app.displaySubtitle {
                                Text(line)
                                    .font(Theme.Typography.body)
                                    .foregroundStyle(.brewTextSecondary)
                                    .lineLimit(2)
                            }
                        }
                        .allowsHitTesting(false)
                        GetButton(app: app, size: .large)
                            .padding(.top, Theme.Spacing.m)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.Spacing.xxxl)
            }
            .background { ProductLinkLayer(app: app) }
            .cardChrome(radius: Theme.Radius.hero, hoverable: true)
    }
}

// MARK: - Ranked panel

/// A list card of ranked chart rows that shows as many rows (5, 4 or 3) as fit the height it's offered, so it ends
/// level with the hero beside it; offered no height, it shows five. The apps it shows go up as
/// `RankedPanelShownApps`, so the page can leave them out of the list below.
struct RankedPanel: View {
    let title: String
    let seeAll: StoreRoute?
    let entries: [ChartEntry]

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel(rows: 5)
            panel(rows: 4)
            panel(rows: 3)
        }
    }

    private func panel(rows: Int) -> some View {
        let shown = entries.prefix(rows)
        let lastID = shown.last?.id
        return ListCard(title, seeAll: seeAll) {
            ForEach(shown) { entry in
                AppListRow(app: entry.app, rank: entry.rank)
                    .fillsListCard(isLast: entry.id == lastID)
            }
        }
        .preference(key: RankedPanelShownApps.self, value: shown.map(\.app.id))
    }
}

/// The apps a `RankedPanel` shows (only the rows that fit its height).
nonisolated struct RankedPanelShownApps: PreferenceKey {
    static let defaultValue: [AppID] = []

    static func reduce(value: inout [AppID], nextValue: () -> [AppID]) {
        value += nextValue()
    }
}

extension View {
    /// Lets the last row of a list card take up spare height, so cards in a row share one height without a gap
    /// under their surface.
    func fillsListCard(isLast: Bool) -> some View {
        frame(maxHeight: isLast ? .infinity : nil, alignment: .top)
    }
}

#Preview("Hero row and ranked rows") {
    let model = HopperyModel.preview()
    return ScrollView {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
            HeroRowLayout {
                HeroSlot(state: .fallback(SampleData.app("raycast")))
                RankedPanel(title: "Trending", seeAll: .chart(.trending), entries: model.chart(.trending, limit: 5))
            }
            RowBlocks(model.chart(.topCasks, limit: 20), order: .ranked,
                      separatorInset: AppListRow.textInset(ranked: true)) { entry in
                AppListRow(app: entry.app, rank: entry.rank)
            }
        }
        .padding(Theme.Spacing.pageMargin)
    }
    .background(Color.brewCanvas)
    .frame(width: 1100, height: 1200)
    .environment(model)
}

#Preview("Hero row loading, dark") {
    let model = HopperyModel.preview()
    return VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
        HeroRowLayout {
            HeroSlot(state: .loading)
            RankedPanel(title: "Trending", seeAll: nil, entries: model.chart(.trending, limit: 5))
        }
    }
    .padding(Theme.Spacing.pageMargin)
    .background(Color.brewCanvas)
    .frame(width: 1000, height: 820)
    .environment(model)
    .preferredColorScheme(.dark)
}
