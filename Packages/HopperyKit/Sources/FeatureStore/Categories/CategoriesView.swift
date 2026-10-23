//
//  CategoriesView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Every category of one side of the store, as cards (`CategoryCard`), each opening its category page.
///
/// - Apps (casks): the icons of the category's three most popular apps, its name and how many it holds.
/// - Formulae (expert mode): the category's symbol, its name, how many it holds and its three most installed formulae
///   by name; formulae have no icons.
///
/// Both with a "Show in Sidebar" checkbox: the sidebar has a group of pinned categories for each side.
public struct CategoriesView: View {
    private let kind: PackageKind

    @EnvironmentModel private var model

    /// - Parameter kind: which side's categories: the apps' ("casks" in expert mode) or the command line tools'
    ///   ("formulae").
    public init(kind: PackageKind = .cask) {
        self.kind = kind
    }

    public var body: some View {
        let title = SidebarItem.categories(kind).title(expert: model.preferences.expertMode)
        CatalogGate(title: title, loading: .cards(count: 12)) {
            StorePage(title: title, subtitle: subtitle) {
                CategoryGrid(kind: kind)
            }
        }
    }

    private var subtitle: String {
        switch kind {
        case .cask:
            return "Choose the categories the sidebar shows."
        case .formula:
            guard let installer = model.storeFormulaInstaller else {
                return "Homebrew isn’t set up yet, so formulae can’t be installed."
            }
            return installer.kind == .zerobrew
                ? "Programs you use in Terminal. New ones install with zerobrew."
                : "Programs you use in Terminal. Choose the categories the sidebar shows."
        }
    }
}

/// An adaptive grid of category cards, at least 232 pt wide (three across in the default window).
private struct CategoryGrid: View {
    let kind: PackageKind

    @EnvironmentModel private var model

    var body: some View {
        let categories = model.categories(of: kind)
        if categories.isEmpty {
            if kind == .formula, model.isLoadingFormulae {
                // Expert mode was just turned on: the formulae arrive with the catalog being rebuilt.
                FormulaeLoading()
            } else {
                EmptyStateView(
                    "No Categories",
                    systemImage: "square.grid.2x2",
                    message: "Categories appear when \(model.preferences.noun(for: kind).plural) are available."
                )
            }
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 232), spacing: Theme.Spacing.itemGap, alignment: .top)],
                alignment: .leading,
                spacing: Theme.Spacing.itemGap
            ) {
                ForEach(categories) { category in
                    CategoryCard(category: category, kind: kind)
                }
            }
        }
    }
}

#Preview("Categories") {
    NavigationStack {
        CategoriesView()
    }
    .frame(width: 1100, height: 700)
    .environment(HopperyModel.preview())
}

#Preview("Categories, dark") {
    NavigationStack {
        CategoriesView()
    }
    .frame(width: 900, height: 600)
    .environment(HopperyModel.preview())
    .preferredColorScheme(.dark)
}

#Preview("Formula Categories") {
    NavigationStack {
        CategoriesView(kind: .formula)
    }
    .frame(width: 1100, height: 700)
    .environment(HopperyModel.preview(expertMode: true))
}
