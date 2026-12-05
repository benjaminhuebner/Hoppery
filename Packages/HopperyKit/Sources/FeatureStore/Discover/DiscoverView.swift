//
//  DiscoverView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The store's front page: `DiscoverPage` once the catalog is there, its placeholder before.
public struct DiscoverView: View {
    public init() {}

    public var body: some View {
        CatalogGate(title: String(localized: "Discover", bundle: #bundle)) {
            DiscoverPlaceholder()
        } content: {
            DiscoverPage()
        }
    }
}

// MARK: - Placeholder

/// What Discover shows while the catalog loads, shaped like the page so nothing jumps when it arrives: the hero card,
/// the room of its page dots, the hairline, a section title and a grid of lockups (3 × 2, or 2 × 3 in a narrow
/// window). Static shapes, no text, no shimmer.
private struct DiscoverPlaceholder: View {
    @State private var width = HeroGeometry.defaultWidth

    var body: some View {
        let columns = width >= 860 ? 3 : 2
        VStack(alignment: .leading, spacing: 0) {
            SkeletonShape(height: HeroGeometry.cardHeight, radius: FeaturedHero.cornerRadius)
            Color.clear.frame(height: HeroGeometry.dotsHeight)
            SectionDivider()
            SkeletonShape(width: 140, height: 20)
                .padding(.bottom, Theme.Spacing.titleGap)
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: Theme.Spacing.itemGap, alignment: .top),
                    count: columns
                ),
                alignment: .leading,
                spacing: Theme.Spacing.itemRowGap
            ) {
                ForEach(0..<6, id: \.self) { _ in
                    LockupSkeleton()
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded()
        } action: { value in
            if value > 0 { width = value }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("Loading apps"))
    }
}

/// The shape of an `AppCard`: the 80 pt icon, two lines and the pill.
private struct LockupSkeleton: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            SkeletonShape(
                width: Theme.IconSize.list, height: Theme.IconSize.list,
                radius: Theme.Radius.icon(for: Theme.IconSize.list)
            )
            VStack(alignment: .leading, spacing: 6) {
                SkeletonShape(width: 120, height: 14)
                SkeletonShape(width: 160, height: 11)
            }
            Spacer(minLength: Theme.Spacing.m)
            SkeletonShape.pill()
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }
}

#Preview("Discover") {
    NavigationStack {
        DiscoverView()
    }
    .frame(width: 1240, height: 1000)
    .environment(HopperyModel.preview())
}

#Preview("Discover, dark, command line tools on") {
    NavigationStack {
        DiscoverView()
    }
    .frame(width: 1240, height: 1000)
    .environment(HopperyModel.preview(expertMode: true))
    .preferredColorScheme(.dark)
}

#Preview("Discover, narrow") {
    NavigationStack {
        DiscoverView()
    }
    .frame(width: 720, height: 900)
    .environment(HopperyModel.preview())
}

#Preview("Discover, first launch") {
    NavigationStack {
        DiscoverView()
    }
    .frame(width: 1100, height: 800)
    .environment(HopperyModel.previewFirstLaunch())
}
