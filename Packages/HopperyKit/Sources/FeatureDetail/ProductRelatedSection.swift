//
//  ProductRelatedSection.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// "Similar Apps" / "More from <developer>": six app cards (two rows of three in a wide window, three rows of two in a
/// narrow one) with "See All".
struct ProductRelatedSection: View {
    let title: String
    let seeAll: StoreRoute?
    let apps: [CatalogApp]

    /// Apps shown per section: full rows of three or of two.
    static let shown = 6

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.titleGap) {
            SectionHeader(title, seeAll: seeAll)
            AppCardGrid(apps: Array(apps.prefix(Self.shown)))
        }
        .padding(.horizontal, Theme.Spacing.pageMargin)
    }
}

#Preview("Related apps") {
    ScrollView {
        ProductRelatedSection(
            title: "Similar Apps", seeAll: .category(.developerTools, kind: .cask),
            apps: ["ghostty", "iterm2", "visual-studio-code", "orbstack", "docker-desktop"].map(SampleData.app)
        )
        .padding(.vertical, Theme.Spacing.xl)
    }
    .background(Color.brewCanvas)
    .frame(width: 1000, height: 420)
    .environment(HopperyModel.preview())
}
