//
//  AppCard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.07.26.
//

import BrewCore
import SwiftUI

// MARK: - App card

/// The app lockup, used wherever apps stand in a grid or on a shelf: the icon, beside it the name, what the app does
/// and an optional note (why it's here: "Because you use Xcode"), and the Get pill at the trailing edge. No box: the
/// grid's spacing groups it. Icon and text open the product page.
public struct AppCard: View {
    private let app: CatalogApp
    private let note: String?

    /// - Parameter note: a quiet third line under what the app does.
    public init(app: CatalogApp, note: String? = nil) {
        self.app = app
        self.note = note
    }

    public var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            NavigationLink(value: app.id) {
                HStack(alignment: .center, spacing: Theme.Spacing.m) {
                    AppIconView(app: app, size: Theme.IconSize.card)
                    VStack(alignment: .leading, spacing: 2) {
                        // A long name takes two lines rather than being truncated.
                        Text(app.name)
                            .cardTitle()
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(app.displaySubtitle ?? "")
                            .secondaryText()
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let note {
                            Text(note)
                                .captionText()
                                .lineLimit(1)
                                .padding(.top, 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            // Not a system button: grids make these cards while they scroll (`RowLinkStyle`).
            .rowLinkStyle()
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows details")
            GetButton(app: app)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appContextMenu(app)
    }
}

// MARK: - App card grid

/// Every app of a list as app cards, built lazily (collection, developer and category pages, related apps).
///
/// With `inPageStack` it is a flat list of rows of cards: put it directly into the page's lazy stack (`PageScroll`),
/// never into a `VStack`, where every row would be built at once. A lazy grid inside the page's lazy stack is laid
/// out again several times for every row it makes.
public struct AppCardGrid: View {
    /// The narrowest an app card's column may get.
    public static let minColumnWidth: CGFloat = 280

    private let apps: [CatalogApp]
    private let inPageStack: Bool

    @Environment(\.pageContentWidth) private var pageWidth

    public init(apps: [CatalogApp], inPageStack: Bool = false) {
        self.apps = apps
        self.inPageStack = inPageStack
    }

    public var body: some View {
        if inPageStack {
            // Nothing until the page's width is known (its first layout): rows of a guessed number of cards would
            // be built and thrown away.
            if let pageWidth {
                // As many columns as the lazy grid's adaptive item would make.
                let gap = Theme.Spacing.itemGap
                let columns = max(1, Int(((pageWidth + gap) / (Self.minColumnWidth + gap)).rounded(.down)))
                let rows = Self.rows(of: apps, across: columns)
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(row.apps) { app in
                            AppCard(app: app)
                        }
                        // A last row that isn't full keeps the columns' width.
                        ForEach(0..<(columns - row.apps.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                    .padding(.bottom, row.id == rows.last?.id ? 0 : Theme.Spacing.itemRowGap)
                }
            }
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Self.minColumnWidth), spacing: Theme.Spacing.itemGap, alignment: .top)],
                alignment: .leading,
                spacing: Theme.Spacing.itemRowGap
            ) {
                ForEach(apps) { app in
                    AppCard(app: app)
                }
            }
        }
    }

    /// The apps in rows of `columns`. A row is known by its first app, so it stays the same row while the list
    /// only grows at its end.
    private static func rows(of apps: [CatalogApp], across columns: Int) -> [CardRow] {
        stride(from: 0, to: apps.count, by: columns).map { start in
            CardRow(apps: Array(apps[start..<min(start + columns, apps.count)]))
        }
    }

    private struct CardRow: Identifiable {
        let apps: [CatalogApp]
        var id: AppID { apps[0].id }
    }
}

#Preview("App cards") {
    let model = HopperyModel.preview()
    return BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.itemRowGap) {
            HStack(alignment: .top, spacing: Theme.Spacing.itemGap) {
                AppCard(app: SampleData.app("raycast"))
                AppCard(app: SampleData.app("firefox"))
            }
        }
        .frame(width: 440)
    }
    .frame(width: 1000, height: 560)
    .environment(model)
}
