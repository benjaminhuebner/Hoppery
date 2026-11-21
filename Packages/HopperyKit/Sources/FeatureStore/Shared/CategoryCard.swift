//
//  CategoryCard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 21.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// A category as a card that opens its page.
///
/// - Apps (casks): the icons of its three most popular apps, the name and how many it holds.
/// - Formulae (expert mode): formulae have no icons (three of Finder's same program icon would say nothing), so the
///   card leads with the category's symbol and names its three most installed formulae under the count.
///
/// On a Categories page both end with the "Show in Sidebar" checkbox, its own control on top of the card's link, so
/// the two never nest (`Preferences.setPinned(_:_:kind:)`). A category is shown by its apps' icons, never by one
/// app's screenshot.
///
/// ```swift
/// CategoryCard(category: .productivity)                               // the Categories page
/// CategoryCard(category: .productivity, showsSidebarCheckbox: false)  // Discover's row
/// CategoryCard(category: .shell, kind: .formula)                      // Formula Categories
/// ```
struct CategoryCard: View {
    let category: AppCategory
    /// The side of the store the card stands for and its page lists.
    var kind: PackageKind = .cask
    /// The "Show in Sidebar" checkbox at the card's end (the Categories pages). Discover's row has none; its context
    /// menu shows the category in the sidebar.
    var showsSidebarCheckbox = true

    @EnvironmentModel private var model
    @Environment(\.openStoreRoute) private var openRoute

    var body: some View {
        let top = model.apps(in: category, kind: kind, limit: 3)
        let count = model.preferences.noun(for: kind).count(model.appCount(in: category, kind: kind))
        let preferences = model.preferences
        let isPinned = preferences.isPinned(category, kind: kind)
        let route = StoreRoute.category(category, kind: kind)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                lead(top)
                Text(category.title)
                    .cardTitle()
                    .lineLimit(1)
                    .padding(.top, Theme.Spacing.m)
                Text(count)
                    .secondaryText()
                    .lineLimit(1)
                    .padding(.top, Theme.Spacing.xxs)
                if kind == .formula {
                    // What the category is, by its best-known names.
                    Text(top.map(\.name).joined(separator: ", "))
                        .secondaryText()
                        .lineLimit(1)
                        .padding(.top, Theme.Spacing.xxs)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if showsSidebarCheckbox {
                Toggle("Show in Sidebar", isOn: Binding(
                    get: { isPinned },
                    set: { preferences.setPinned(category, $0, kind: kind) }
                ))
                .toggleStyle(.checkbox)
                .font(Theme.Typography.secondary)
                .accessibilityLabel("Show \(category.title) in Sidebar")
                .padding(.top, Theme.Spacing.m)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(Theme.Spacing.cardPadding)
        .background {
            NavigationLink(value: route) {
                Color.clear.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(category.title), \(count)")
            .accessibilityHint("Shows the category")
        }
        .cardChrome(hoverable: true)
        .contextMenu {
            if let openRoute {
                Button("Open") { openRoute(route) }
                Divider()
            }
            Button(isPinned ? "Remove from Sidebar" : "Show in Sidebar") {
                preferences.setPinned(category, !isPinned, kind: kind)
            }
        }
    }

    /// What stands for the category above its name, as tall as an icon either way so the cards line up: the apps'
    /// icons, or the category's symbol.
    @ViewBuilder
    private func lead(_ top: [CatalogApp]) -> some View {
        switch kind {
        case .cask:
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(top) { app in
                    AppIconView(app: app, size: Theme.IconSize.listCard)
                }
            }
            .frame(height: Theme.IconSize.listCard)
            // Icons carry their own margin; pull the row out so the first icon lines up with the text.
            .padding(.leading, -Theme.Spacing.xs)
        case .formula:
            Image(systemName: category.symbolName)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(height: Theme.IconSize.listCard)
        }
    }
}

#Preview("Category cards") {
    NavigationStack {
        HStack(alignment: .top, spacing: Theme.Spacing.itemGap) {
            CategoryCard(category: .productivity)
            CategoryCard(category: .developerTools, showsSidebarCheckbox: false)
            CategoryCard(category: .developerTools, kind: .formula)
        }
        .padding(Theme.Spacing.pageMargin)
    }
    .frame(width: 940, height: 240)
    .environment(HopperyModel.preview(expertMode: true))
}
