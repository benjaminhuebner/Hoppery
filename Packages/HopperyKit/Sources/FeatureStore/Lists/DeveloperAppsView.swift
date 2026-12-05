//
//  DeveloperAppsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// All visible apps by one developer, most installed first. The header says how many there are and, when every app
/// lists the same website, links to it: "1 app · mozilla.org".
struct DeveloperAppsView: View {
    private let developer: String

    @EnvironmentModel private var model

    init(developer: String) {
        self.developer = developer
    }

    var body: some View {
        CatalogGate(title: developer, loading: .cards(count: 6)) {
            let apps = model.apps(byDeveloper: developer, limit: 500)
            StorePage(windowTitle: developer) {
                DeveloperHeader(developer: developer, apps: apps)
            } content: {
                if apps.isEmpty {
                    EmptyStateView(String(localized: "No Apps from \(developer)", bundle: #bundle),
                                   systemImage: "person.crop.square",
                                   message: String(localized: "There are no apps from this developer right now.",
                                                   bundle: #bundle))
                } else {
                    AppList(apps, inPageStack: true)
                }
            }
        }
    }
}

/// The developer's name as the page title and under it, in the page subtitle's style, the number of apps and the
/// shared website as a link. The same text block as `PageHeader`, which takes only plain text.
private struct DeveloperHeader: View {
    let developer: String
    let apps: [CatalogApp]

    @EnvironmentModel private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(developer)
                .pageTitle()
                .lineLimit(1)
            if !apps.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(model.preferences.noun(forKindsOf: apps).count(apps.count))
                        .pageSubtitle()
                    if let website {
                        Text(verbatim: " · ")
                            .pageSubtitle()
                            .accessibilityHidden(true)
                        Link(website.host, destination: website.url)
                            .buttonStyle(.brewText)
                            .help(website.url.absoluteString)
                    }
                }
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The website every listed app names (the same host, "www." left out), else nil.
    private var website: (host: String, url: URL)? {
        var shared: (host: String, url: URL)?
        for app in apps {
            guard let url = app.homepage, let host = url.hostWithoutWWW?.lowercased() else { return nil }
            if let shared, shared.host != host { return nil }
            if shared == nil { shared = (host, url) }
        }
        return shared
    }
}
