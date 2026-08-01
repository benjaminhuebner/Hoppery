//
//  CollectionDetailView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Every app in an editorial collection: its title with the one-line description, then app cards for Mac apps, rows
/// for command line tools.
struct CollectionDetailView: View {
    private let collectionID: String

    @EnvironmentModel private var model

    init(collectionID: String) {
        self.collectionID = collectionID
    }

    var body: some View {
        let title = model.collection(collectionID)?.title ?? "Collection"
        CatalogGate(title: title, loading: .cards(count: 10)) {
            if let collection = model.collection(collectionID) {
                let apps = model.apps(collection.appIDs)
                StorePage(title: collection.title, subtitle: collection.subtitle) {
                    if apps.isEmpty {
                        CollectionEmptyState(requiresCommandLine: collection.requiresFormulae)
                    } else {
                        AppList(apps, inPageStack: true)
                    }
                }
            } else {
                EmptyStateView("Collection Not Found", systemImage: "rectangle.stack",
                               message: "It’s no longer available.")
                    .storePageChrome("Collection")
            }
        }
    }
}

private struct CollectionEmptyState: View {
    let requiresCommandLine: Bool

    @EnvironmentModel private var model

    var body: some View {
        if requiresCommandLine && !model.preferences.showCommandLineTools {
            ExpertModeRequiredState("This collection lists command line tools, which are part of expert mode.")
        } else if requiresCommandLine && model.isLoadingFormulae {
            FormulaeLoading()
        } else {
            EmptyStateView("No Apps Available", systemImage: "rectangle.stack",
                           message: "None of these apps can be installed right now.")
        }
    }
}
