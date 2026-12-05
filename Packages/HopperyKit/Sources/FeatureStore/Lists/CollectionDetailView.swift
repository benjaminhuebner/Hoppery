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
        let title = model.collection(collectionID)?.title ?? String(localized: "Collection", bundle: #bundle)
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
                EmptyStateView(String(localized: "Collection Not Found", bundle: #bundle), systemImage: "rectangle.stack",
                               message: String(localized: "It’s no longer available.", bundle: #bundle,
                                               comment: "“It” is a collection of apps."))
                    .storePageChrome(String(localized: "Collection", bundle: #bundle))
            }
        }
    }
}

private struct CollectionEmptyState: View {
    let requiresCommandLine: Bool

    @EnvironmentModel private var model

    var body: some View {
        if requiresCommandLine && !model.preferences.showCommandLineTools {
            ExpertModeRequiredState(String(
                localized: "This collection lists command line tools, which are part of expert mode.", bundle: #bundle
            ))
        } else if requiresCommandLine && model.isLoadingFormulae {
            FormulaeLoading()
        } else {
            EmptyStateView(String(localized: "No Apps Available", bundle: #bundle), systemImage: "rectangle.stack",
                           message: String(localized: "None of these apps can be installed right now.", bundle: #bundle))
        }
    }
}
