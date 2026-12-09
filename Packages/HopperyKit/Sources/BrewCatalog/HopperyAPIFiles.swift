//
//  HopperyAPIFiles.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.12.26.
//

import BrewCore
import Foundation

/// A text of the Hoppery API, keyed by language code. English is always there.
typealias APIText = [String: String]

/// A cask or formula as the Hoppery API describes it: what Hoppery knows beyond Homebrew's own data.
struct APIPackage: Codable, Sendable, Hashable {
    /// A cask's token.
    var token: String?
    /// A formula's name.
    var name: String?
    var displayName: String?
    var subtitle: APIText?
    var description: APIText?
    var editorsNote: APIText?
    var categories: [AppCategory]?
    var tags: [String]?
    var developer: String?
    var icon: URL?
    var screenshots: [URL]?
    var bundleIdentifier: String?
    var appStoreID: Int?
    var isOpenSource: Bool?
}

/// `casks.json`.
struct APICasks: Codable, Sendable {
    var updatedAt: Date
    var casks: [APIPackage]
}

/// `formulae.json`.
struct APIFormulae: Codable, Sendable {
    var updatedAt: Date
    var formulae: [APIPackage]
}

/// `updated.json`: when Homebrew last got a new version of each cask and formula, within the last `days` days.
struct APIUpdated: Codable, Sendable {
    var updatedAt: Date
    var days: Int
    /// Cask token → the time of its newest version.
    var casks: [String: Date]
    /// Formula name → the time of its newest version.
    var formulae: [String: Date]
}

/// `discover.json`: the featured apps and the collections, each shown until its `validUntil`.
struct APIDiscover: Codable, Sendable {
    struct Featured: Codable, Sendable, Hashable {
        var app: AppID
        var kind: String
        var label: APIText
        var title: APIText
        var reason: APIText
        var image: URL?
        var validUntil: Date
    }

    struct Collection: Codable, Sendable, Hashable {
        var id: String
        var title: APIText
        var subtitle: APIText?
        var apps: [AppID]
        var requiresFormulae: Bool?
        var validUntil: Date?
    }

    var updatedAt: Date
    var edition: String?
    var featured: [Featured]
    var collections: [Collection]
}

/// The API's files that come with the app (`Resources/Seed*.json`), used offline and on first launch.
struct APISeed: Sendable {
    var casks: APICasks?
    var formulae: APIFormulae?
    var discover: APIDiscover?

    static let none = APISeed()

    /// Decoded once per launch.
    static let bundled = APISeed(casks: load("SeedCasks"), formulae: load("SeedFormulae"), discover: load("SeedDiscover"))

    private static func load<Value: Decodable>(_ name: String) -> Value? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder.brew.decode(Value.self, from: data)
        } catch {
            catalogLog.error("Bundled \(name, privacy: .public).json is unreadable: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

enum APICatalog {
    /// The API's files as the curated catalog the store merges, without what ended before `now`.
    static func curated(casks: APICasks?, formulae: APIFormulae?, discover: APIDiscover?, now: Date) -> CuratedCatalog {
        var catalog = CuratedCatalog(
            generatedAt: [casks?.updatedAt, formulae?.updatedAt, discover?.updatedAt].compactMap(\.self).max())
        var iconTokens: [String] = []
        let packages = (casks?.casks ?? []).map { (PackageKind.cask, $0) }
            + (formulae?.formulae ?? []).map { (PackageKind.formula, $0) }
        for (kind, package) in packages {
            guard let token = package.token ?? package.name else { continue }
            let id = AppID(kind: kind, token: token)
            if let categories = package.categories, !categories.isEmpty { catalog.categories[id.rawValue] = categories }
            if let bundleIdentifier = package.bundleIdentifier { catalog.bundleIdentifiers[id.rawValue] = bundleIdentifier }
            var iconURL: URL?
            if let icon = package.icon {
                // CaskFlow's icons go by token list, like the icons the store reads from CaskFlow itself.
                if kind == .cask, icon == HopperyAPI.caskFlowIconURL(token: token) {
                    iconTokens.append(token)
                } else {
                    iconURL = icon
                }
            }
            if let entry = entry(package, iconURL: iconURL) { catalog.apps[id.rawValue] = entry }
        }
        catalog.iconTokens = casks == nil ? nil : iconTokens

        guard let discover else { return catalog }
        catalog.stories = discover.featured.enumerated().compactMap { index, item in
            guard item.validUntil > now, let title = item.title["en"] else { return nil }
            let localizations = translations(of: [item.label, item.title, item.reason]) { language in
                CuratedText(eyebrow: item.label[language], title: item.title[language], body: item.reason[language])
            }
            return FeaturedStory(id: "\(discover.edition ?? "featured")-\(index)", eyebrow: item.label["en"] ?? "",
                                 title: title, body: item.reason["en"], appIDs: [item.app], imageURL: item.image,
                                 requiresFormulae: item.app.kind == .formula, localizations: localizations)
        }
        catalog.collections = discover.collections.compactMap { item in
            if let end = item.validUntil, end <= now { return nil }
            guard let title = item.title["en"] else { return nil }
            let localizations = translations(of: [item.title, item.subtitle].compactMap(\.self)) { language in
                CuratedText(subtitle: item.subtitle?[language], title: item.title[language])
            }
            return EditorialCollection(id: item.id, title: title, subtitle: item.subtitle?["en"], appIDs: item.apps,
                                       requiresFormulae: item.requiresFormulae ?? false, localizations: localizations)
        }
        return catalog
    }

    private static func entry(_ package: APIPackage, iconURL: URL?) -> CuratedEntry? {
        let curated = package.displayName != nil || package.subtitle != nil || package.description != nil
            || package.editorsNote != nil || package.tags != nil || package.developer != nil
            || package.screenshots != nil || package.appStoreID != nil || package.isOpenSource != nil || iconURL != nil
        guard curated else { return nil }
        let localizations = translations(of: [package.subtitle, package.description, package.editorsNote].compactMap(\.self)) {
            CuratedText(subtitle: package.subtitle?[$0], description: package.description?[$0],
                        editorsNote: package.editorsNote?[$0])
        }
        return CuratedEntry(
            name: package.displayName, subtitle: package.subtitle?["en"], description: package.description?["en"],
            categories: package.categories, tags: package.tags, developer: package.developer, iconURL: iconURL,
            screenshots: package.screenshots, bundleIdentifier: package.bundleIdentifier,
            isOpenSource: package.isOpenSource, editorsNote: package.editorsNote?["en"], appStoreID: package.appStoreID,
            localizations: localizations)
    }

    /// The other languages of `texts`, each made by `make`; nil when there are none.
    private static func translations(of texts: [APIText], _ make: (String) -> CuratedText) -> [String: CuratedText]? {
        let languages = Set(texts.flatMap(\.keys)).subtracting(["en"])
        guard !languages.isEmpty else { return nil }
        return Dictionary(uniqueKeysWithValues: languages.map { ($0, make($0)) })
    }
}
