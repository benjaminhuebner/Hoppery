//
//  TrendingCard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 21.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// One trending app as a card: its real window on top (16:10, top-aligned), the app's icon large in front of it, half
/// over the picture's lower edge, the Get pill on the same line at the trailing end, then the name and what the app
/// does in up to two lines. No text lies on the picture. The whole card opens the product page; the pill is its own
/// button.
struct TrendingCard: View {
    let item: HeroItem

    /// The picture's width over its height.
    static let aspect: CGFloat = 16.0 / 10
    /// The size the card decodes its screenshot at (cards are at most about 450 pt wide).
    static let screenshotPixelSize: CGFloat = 900
    /// The icon's frame: the product page's size, the largest the app shows an icon at.
    static let iconSize = Theme.IconSize.product
    /// What stands under the picture: the icon's lower half, the name, two lines and the card's padding.
    static let textHeight: CGFloat = iconSize / 2 + 6 + 19 + 2 + 30 + Theme.Spacing.cardPadding

    var body: some View {
        let app = item.app
        VStack(alignment: .leading, spacing: 0) {
            ArtworkView(url: item.screenshotURL, aspect: Self.aspect, maxPixelSize: Self.screenshotPixelSize,
                        zoomsOnHover: false)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom, spacing: Theme.Spacing.m) {
                    AppIconView(app: app, size: Self.iconSize)
                        // Icons carry their own margin (12 pt at this size); pull it out so the icon lines up with the name.
                        .padding(.leading, -Theme.Spacing.m)
                        .allowsHitTesting(false)
                    Spacer(minLength: 0)
                    GetButton(app: app)
                        // Centered on the icon's lower half, which stands under the picture.
                        .padding(.bottom, Self.iconSize / 4 - 13 + 6)
                }
                // Half of the icon stands on the picture.
                .padding(.top, -Self.iconSize / 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .cardTitle()
                        .lineLimit(1)
                    Text(app.displaySubtitle ?? "")
                        .secondaryText()
                        .lineLimit(2, reservesSpace: true)
                }
                // 6 pt under the icon's frame: an icon drawn without the usual margin fills the frame to its edge.
                .padding(.top, 6)
                .allowsHitTesting(false)
            }
            .padding(.horizontal, Theme.Spacing.cardPadding)
            .padding(.bottom, Theme.Spacing.cardPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ProductLinkLayer(app: app) }
        .cardChrome(hoverable: true)
        .appContextMenu(app)
    }
}

/// A trending card's place while the screenshots are looked up: the same outline, standing still.
struct TrendingCardPlaceholder: View {
    var body: some View {
        VStack(spacing: 0) {
            Color.brewFill.aspectRatio(TrendingCard.aspect, contentMode: .fit)
            Color.clear.frame(height: TrendingCard.textHeight)
        }
        .cardChrome()
        .accessibilityHidden(true)
    }
}

#Preview("Trending cards") {
    NavigationStack {
        HStack(alignment: .top, spacing: Theme.Spacing.itemGap) {
            TrendingCard(item: HeroItem(app: SampleData.app("raycast"), screenshotURL: URL(string: "https://example.com/a.png")!))
            TrendingCardPlaceholder()
        }
        .padding(Theme.Spacing.pageMargin)
    }
    .frame(width: 720, height: 420)
    .environment(HopperyModel.preview())
}
