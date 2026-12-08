//
//  CuratedCatalog.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.10.26.
//

import Foundation

// MARK: - Curated catalog (schema v1)
//
// What the Hoppery API's casks, formulae and Discover files say, in one value (`APICatalog` in BrewCatalog makes it).
// Map keys are AppID raw values ("cask:firefox").

public struct CuratedCatalog: Codable, Sendable, Hashable {
    public var schemaVersion: Int
    public var generatedAt: Date?
    /// Rich, reviewed entries for popular apps.
    public var apps: [String: CuratedEntry]
    /// Bulk category assignment for everything else (first = primary).
    public var categories: [String: [AppCategory]]
    /// Bulk bundle identifiers (from CaskFlow app identities / harvested Info.plist).
    public var bundleIdentifiers: [String: String]
    /// Tokens that have a CaskFlow icon (lets the client skip 404s). Optional.
    public var iconTokens: [String]?
    public var collections: [EditorialCollection]
    public var stories: [FeaturedStory]

    public init(schemaVersion: Int = 1, generatedAt: Date? = nil, apps: [String: CuratedEntry] = [:],
                categories: [String: [AppCategory]] = [:], bundleIdentifiers: [String: String] = [:],
                iconTokens: [String]? = nil, collections: [EditorialCollection] = [], stories: [FeaturedStory] = []) {
        self.schemaVersion = schemaVersion; self.generatedAt = generatedAt; self.apps = apps
        self.categories = categories; self.bundleIdentifiers = bundleIdentifiers; self.iconTokens = iconTokens
        self.collections = collections; self.stories = stories
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt)
        apps = try c.decodeIfPresent([String: CuratedEntry].self, forKey: .apps) ?? [:]
        categories = try c.decodeIfPresent([String: [AppCategory]].self, forKey: .categories) ?? [:]
        bundleIdentifiers = try c.decodeIfPresent([String: String].self, forKey: .bundleIdentifiers) ?? [:]
        iconTokens = try c.decodeIfPresent([String].self, forKey: .iconTokens)
        collections = try c.decodeIfPresent([EditorialCollection].self, forKey: .collections) ?? []
        stories = try c.decodeIfPresent([FeaturedStory].self, forKey: .stories) ?? []
    }

    public static let empty = CuratedCatalog()
}

public struct CuratedEntry: Codable, Sendable, Hashable {
    /// Display name override, e.g. "Firefox" instead of Homebrew's "Mozilla Firefox".
    public var name: String?
    public var subtitle: String?
    public var description: String?
    public var categories: [AppCategory]?
    public var tags: [String]?
    public var developer: String?
    public var iconURL: URL?
    public var screenshots: [URL]?
    public var bundleIdentifier: String?
    public var isOpenSource: Bool?
    public var editorsNote: String?
    /// Mac App Store id if the same app is listed there (used for the "View in App Store" link).
    public var appStoreID: Int?
    /// Where the text came from: "ai", "developer", "editor".
    public var provenance: String?
    /// Translations of `subtitle`, `description` and `editorsNote`, keyed by language ("de").
    public var localizations: [String: CuratedText]?

    public init(name: String? = nil, subtitle: String? = nil, description: String? = nil, categories: [AppCategory]? = nil,
                tags: [String]? = nil, developer: String? = nil, iconURL: URL? = nil, screenshots: [URL]? = nil,
                bundleIdentifier: String? = nil, isOpenSource: Bool? = nil, editorsNote: String? = nil,
                appStoreID: Int? = nil, provenance: String? = nil, localizations: [String: CuratedText]? = nil) {
        self.name = name; self.subtitle = subtitle; self.description = description; self.categories = categories; self.tags = tags
        self.developer = developer; self.iconURL = iconURL; self.screenshots = screenshots
        self.bundleIdentifier = bundleIdentifier; self.isOpenSource = isOpenSource; self.editorsNote = editorsNote
        self.appStoreID = appStoreID; self.provenance = provenance; self.localizations = localizations
    }
}

// MARK: - Translations

/// The translated text of a curated entry, story or collection (`localizations.<language>` in the catalog). A field
/// left out keeps the English.
public struct CuratedText: Codable, Sendable, Hashable {
    public var subtitle: String?
    public var description: String?
    public var editorsNote: String?
    public var eyebrow: String?
    public var title: String?
    public var body: String?

    public init(subtitle: String? = nil, description: String? = nil, editorsNote: String? = nil,
                eyebrow: String? = nil, title: String? = nil, body: String? = nil) {
        self.subtitle = subtitle; self.description = description; self.editorsNote = editorsNote
        self.eyebrow = eyebrow; self.title = title; self.body = body
    }
}

extension [String: CuratedText] {
    /// The translation for `language` ("de" also takes "de-AT"), or nil.
    func text(for language: String) -> CuratedText? {
        self[language] ?? first { Locale.Language(identifier: $0.key).languageCode?.identifier == language }?.value
    }
}

extension CuratedCatalog {
    /// The catalog with its texts in `language` where it has a translation, in English everywhere else.
    public func localized(to language: Locale.Language) -> CuratedCatalog {
        guard let code = language.languageCode?.identifier, code != "en" else { return self }
        var copy = self
        copy.apps = apps.mapValues { entry in
            guard let text = entry.localizations?.text(for: code) else { return entry }
            var entry = entry
            entry.subtitle = text.subtitle ?? entry.subtitle
            entry.description = text.description ?? entry.description
            entry.editorsNote = text.editorsNote ?? entry.editorsNote
            return entry
        }
        copy.collections = collections.map { collection in
            guard let text = collection.localizations?.text(for: code) else { return collection }
            var collection = collection
            collection.title = text.title ?? collection.title
            collection.subtitle = text.subtitle ?? collection.subtitle
            return collection
        }
        copy.stories = stories.map { story in
            guard let text = story.localizations?.text(for: code) else { return story }
            var story = story
            story.eyebrow = text.eyebrow ?? story.eyebrow
            story.title = text.title ?? story.title
            story.body = text.body ?? story.body
            return story
        }
        return copy
    }
}
