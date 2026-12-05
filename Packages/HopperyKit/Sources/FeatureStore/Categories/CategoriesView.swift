//
//  CategoriesView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.07.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Every category of one side of the store as cards, each opening its category page.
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
            return String(localized: "Choose the categories the sidebar shows.", bundle: #bundle)
        case .formula:
            guard let installer = model.storeFormulaInstaller else {
                return String(localized: "Homebrew isn’t set up yet, so formulae can’t be installed.", bundle: #bundle)
            }
            return installer.kind == .zerobrew
                ? String(localized: "Programs you use in Terminal. New ones install with zerobrew.", bundle: #bundle)
                : String(localized: "Programs you use in Terminal. Choose the categories the sidebar shows.",
                         bundle: #bundle)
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
                let noun = model.preferences.noun(for: kind).plural
                EmptyStateView(
                    String(localized: "No Categories", bundle: #bundle),
                    systemImage: "square.grid.2x2",
                    message: String(localized: "Categories appear when \(noun) are available.", bundle: #bundle,
                                    comment: "The variable is “apps”, “command line tools”, “casks” or “formulae”.")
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
