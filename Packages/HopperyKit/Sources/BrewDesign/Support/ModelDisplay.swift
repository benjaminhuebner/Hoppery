//
//  ModelDisplay.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.07.26.
//

import BrewCore

// How BrewCore's models read on screen.

extension CatalogApp {
    /// The line under an app's name: curated subtitle, else the Homebrew description, else the category.
    public var displaySubtitle: String? {
        if let subtitle, !subtitle.isEmpty { return subtitle }
        if let summary, !summary.isEmpty { return summary }
        return category?.title
    }
}

extension SourceKind {
    /// SF Symbol for places without room for a logo (and in previews, which have no app bundle).
    var symbolName: String {
        switch self {
        case .homebrew: "mug"
        case .zerobrew: "bolt"
        }
    }
}

extension OperationKind {
    /// Outcome word for a finished operation: "Installed", "Updated", "Removed".
    var pastTense: String {
        switch self {
        case .install, .bootstrap: "Installed"
        case .update, .maintenance: "Updated"
        case .uninstall: "Removed"
        }
    }
}
