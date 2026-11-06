//
//  KindNoun.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// The words for the packages on one side of the store (`CatalogApp.listedKind`), in the forms texts need.
///
/// Outside expert mode they are "apps" and "command line tools"; expert mode uses Homebrew's "casks" and "formulae".
/// Every text that names a side takes its words from here, so the two vocabularies never mix on one screen. Texts
/// that aren't about a kind keep the everyday word in both modes ("My Apps", "Install All…").
///
/// ```swift
/// let casks = model.preferences.noun(for: .cask)
/// casks.count(1_204)            // "1,204 apps"; "1,204 casks" in expert mode
/// "All \(casks.pluralTitle)"    // "All Apps"; "All Casks"
/// ```
public struct KindNoun: Hashable, Sendable {
    /// In a sentence: "app", "cask", "command line tool", "formula".
    public let singular: String
    /// In a sentence: "apps", "casks", "command line tools", "formulae".
    public let plural: String
    /// As a heading: "App", "Cask", "Command Line Tool", "Formula".
    public let title: String
    /// As a heading: "Apps", "Casks", "Command Line Tools", "Formulae".
    public let pluralTitle: String

    private func form(for count: Int) -> String {
        count == 1 ? singular : plural
    }

    /// The heading form for `count` of them: "App" for one, else "Apps".
    public func titleForm(for count: Int) -> String {
        count == 1 ? title : pluralTitle
    }

    /// "1 app", "1,204 apps".
    public func count(_ value: Int) -> String {
        "\(value.formatted(.number.locale(Self.locale))) \(form(for: value))"
    }

    /// "1 App", "8 Apps" (a button's title).
    public func titleCount(_ value: Int) -> String {
        "\(value.formatted(.number.locale(Self.locale))) \(titleForm(for: value))"
    }

    /// English digits and grouping, like every number in the app (`Formatters.locale`).
    private static let locale = Locale(identifier: "en_US")
}

extension PackageKind {
    /// Homebrew's words in expert mode, the everyday ones otherwise.
    public func noun(expert: Bool) -> KindNoun {
        switch (self, expert) {
        case (.cask, false): KindNoun(singular: "app", plural: "apps", title: "App", pluralTitle: "Apps")
        case (.cask, true): KindNoun(singular: "cask", plural: "casks", title: "Cask", pluralTitle: "Casks")
        case (.formula, false):
            KindNoun(singular: "command line tool", plural: "command line tools",
                     title: "Command Line Tool", pluralTitle: "Command Line Tools")
        case (.formula, true):
            KindNoun(singular: "formula", plural: "formulae", title: "Formula", pluralTitle: "Formulae")
        }
    }
}

extension Preferences {
    /// The words for one side of the store in the current mode.
    public func noun(for kind: PackageKind) -> KindNoun {
        kind.noun(expert: expertMode)
    }

    /// The words for a list's contents: its side's when all apps are on one side, else the everyday "apps".
    public func noun(forKindsOf apps: some Sequence<CatalogApp>) -> KindNoun {
        let kinds = Set(apps.lazy.map(\.listedKind))
        return kinds.count > 1 ? PackageKind.cask.noun(expert: false) : noun(for: kinds.first ?? .cask)
    }
}
