//
//  KindNoun.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// The words for one side of the store: "apps" and "command line tools", or Homebrew's "casks" and "formulae" in
/// expert mode. Every text that names a side takes its words from here, so the two vocabularies never mix.
public struct KindNoun: Hashable, Sendable {
    /// Which words these are. French and other languages inflect the words around a noun, so a sentence that names
    /// the side is written out once per variant instead of taking the noun as a variable.
    public enum Variant: Hashable, Sendable {
        case apps, casks, commandLineTools, formulae
    }

    public let variant: Variant
    /// In a sentence: "apps", "casks", "command line tools", "formulae".
    public let plural: String
    /// As a heading: "App", "Cask", "Command Line Tool", "Formula".
    public let title: String
    /// As a heading: "Apps", "Casks", "Command Line Tools", "Formulae".
    public let pluralTitle: String

    /// "1 app", "1,204 apps".
    public func count(_ value: Int) -> String {
        switch variant {
        case .apps:
            String(localized: "\(value) apps", bundle: #bundle, locale: Self.locale, comment: "A number of Mac apps.")
        case .casks:
            String(localized: "\(value) casks", bundle: #bundle, locale: Self.locale,
                   comment: "A number of Homebrew’s app packages.")
        case .commandLineTools:
            String(localized: "\(value) command line tools", bundle: #bundle, locale: Self.locale,
                   comment: "A number of command line tools.")
        case .formulae:
            String(localized: "\(value) formulae", bundle: #bundle, locale: Self.locale,
                   comment: "A number of Homebrew’s command line packages.")
        }
    }

    /// "1 App", "8 Apps" (a button's title).
    public func titleCount(_ value: Int) -> String {
        switch variant {
        case .apps:
            String(localized: "\(value) Apps", bundle: #bundle, locale: Self.locale,
                   comment: "A number of Mac apps in a button’s title.")
        case .casks:
            String(localized: "\(value) Casks", bundle: #bundle, locale: Self.locale,
                   comment: "A number of Homebrew’s app packages in a button’s title.")
        case .commandLineTools:
            String(localized: "\(value) Command Line Tools", bundle: #bundle, locale: Self.locale,
                   comment: "A number of command line tools in a button’s title.")
        case .formulae:
            String(localized: "\(value) Formulae", bundle: #bundle, locale: Self.locale,
                   comment: "A number of Homebrew’s command line packages in a button’s title.")
        }
    }

    /// The digits and grouping of every number in the app (`Formatters.locale`).
    private static let locale = AppLocale.display
}

extension PackageKind {
    /// Homebrew's words in expert mode, the everyday ones otherwise.
    public func noun(expert: Bool) -> KindNoun {
        switch (self, expert) {
        case (.cask, false):
            KindNoun(variant: .apps,
                     plural: String(localized: "apps", bundle: #bundle, comment: "Mac apps, in a sentence."),
                     title: String(localized: "App", bundle: #bundle, comment: "One Mac app, as a heading."),
                     pluralTitle: String(localized: "Apps", bundle: #bundle, comment: "Mac apps, as a heading."))
        case (.cask, true):
            KindNoun(variant: .casks,
                     plural: String(localized: "casks", bundle: #bundle,
                                    comment: "Homebrew’s word for app packages, in a sentence."),
                     title: String(localized: "Cask", bundle: #bundle,
                                   comment: "Homebrew’s word for an app package, as a heading."),
                     pluralTitle: String(localized: "Casks", bundle: #bundle,
                                         comment: "Homebrew’s word for app packages, as a heading."))
        case (.formula, false):
            KindNoun(variant: .commandLineTools,
                     plural: String(localized: "command line tools", bundle: #bundle, comment: "In a sentence."),
                     title: String(localized: "Command Line Tool", bundle: #bundle, comment: "As a heading."),
                     pluralTitle: String(localized: "Command Line Tools", bundle: #bundle, comment: "As a heading."))
        case (.formula, true):
            KindNoun(variant: .formulae,
                     plural: String(localized: "formulae", bundle: #bundle,
                                    comment: "Homebrew’s word for command line packages, in a sentence."),
                     title: String(localized: "Formula", bundle: #bundle,
                                   comment: "Homebrew’s word for a command line package, as a heading."),
                     pluralTitle: String(localized: "Formulae", bundle: #bundle,
                                         comment: "Homebrew’s word for command line packages, as a heading."))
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
