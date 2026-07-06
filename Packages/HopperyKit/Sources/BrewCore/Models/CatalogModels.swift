//
//  CatalogModels.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import Foundation

/// One way to get an app: a specific source + token. A `CatalogApp` may have several offers
/// (e.g. a formula available from zerobrew *and* Homebrew); they are sorted by source priority.
public struct SourceOffer: Hashable, Codable, Sendable, Identifiable {
    public var sourceID: SourceID
    public var sourceKind: SourceKind
    public var sourceName: String
    /// Token understood by the backend: cask token or formula name (a tap package's full name).
    public var token: String
    public var kind: PackageKind
    public var version: String?

    public var id: String { "\(sourceID.rawValue)|\(kind.rawValue)|\(token)" }

    public init(sourceID: SourceID, sourceKind: SourceKind, sourceName: String, token: String, kind: PackageKind, version: String?) {
        self.sourceID = sourceID; self.sourceKind = sourceKind; self.sourceName = sourceName
        self.token = token; self.kind = kind; self.version = version
    }
}

/// The merged, de-duplicated app the UI shows. Built by `CatalogService.loadSnapshot(_:policy:)`.
public struct CatalogApp: Hashable, Codable, Sendable, Identifiable {
    public var id: AppID
    public var kind: PackageKind
    public var name: String
    /// Short one-liner shown under the name (App Store "subtitle"). Curated or derived from `summary`.
    public var subtitle: String?
    /// Short factual description (Homebrew `desc`).
    public var summary: String?
    /// Longer description (curated catalog). May contain paragraphs separated by "\n\n".
    public var longDescription: String?
    public var developer: String?
    public var homepage: URL?
    /// The GitHub repository named by Homebrew's data (homepage or download URL). Set only for tap packages, which
    /// have no catalog icon, so the artwork service can look for one there (`ArtworkRequest.iconPages`).
    public var repository: URL?
    public var version: String?
    public var iconURL: URL?
    public var screenshots: [URL]
    public var categories: [AppCategory]
    public var bundleIdentifier: String?
    public var minimumSystemVersion: String?
    public var autoUpdates: Bool
    public var isDeprecated: Bool
    public var isOpenSource: Bool?
    public var license: String?
    public var caveats: String?
    public var editorsNote: String?
    /// Homebrew analytics: installs in the last 30 days (casks: cask-install, formulae: install-on-request).
    public var installs30d: Int?
    public var appArtifacts: [String]
    public var dependencies: [String]
    public var hasDeepUninstall: Bool
    /// True for formulae and for casks without an app (binary-only casks, SDKs, runtimes). Hidden outside expert mode.
    public var isCommandLine: Bool
    /// When the package first appeared in Homebrew (CaskFlow `added_dates`), for "New" shelves.
    public var addedDate: Date?
    /// Leftover paths declared by the package (cask `zap`), `~` unexpanded.
    public var declaredLeftovers: [String]
    /// Every source that can install this app, sorted by the user's source priority.
    public var offers: [SourceOffer]
    /// Lower-cased haystack for search (name, token, subtitle, summary, tags, developer).
    public var searchText: String

    /// The store side that lists the app: `.cask` for Mac apps, `.formula` for everything used in Terminal,
    /// including casks without an app (`codex`). Every list, chart, count and search scope is split by this.
    public var listedKind: PackageKind { isCommandLine ? .formula : .cask }

    public var token: String { id.token }
    public var preferredOffer: SourceOffer? { offers.first }
    public var category: AppCategory? { categories.first }
    /// A cask's release channel (`firefox@nightly`), which shelves and recommendations skip. Versioned formulae
    /// (`python@3.13`) are often the main package and don't count.
    public var isChannelVariant: Bool { kind == .cask && id.rawValue.contains("@") }

    public init(
        id: AppID, kind: PackageKind, name: String, subtitle: String? = nil, summary: String? = nil,
        longDescription: String? = nil, developer: String? = nil, homepage: URL? = nil, version: String? = nil,
        iconURL: URL? = nil, screenshots: [URL] = [], categories: [AppCategory] = [],
        bundleIdentifier: String? = nil, minimumSystemVersion: String? = nil, autoUpdates: Bool = false,
        isDeprecated: Bool = false, isOpenSource: Bool? = nil, license: String? = nil, caveats: String? = nil,
        editorsNote: String? = nil, installs30d: Int? = nil, appArtifacts: [String] = [],
        dependencies: [String] = [], hasDeepUninstall: Bool = false, isCommandLine: Bool? = nil, addedDate: Date? = nil,
        declaredLeftovers: [String] = [], offers: [SourceOffer] = [], searchText: String? = nil,
        repository: URL? = nil
    ) {
        self.id = id; self.kind = kind; self.name = name; self.subtitle = subtitle; self.summary = summary
        self.longDescription = longDescription; self.developer = developer; self.homepage = homepage
        self.version = version; self.iconURL = iconURL; self.screenshots = screenshots; self.categories = categories
        self.bundleIdentifier = bundleIdentifier; self.minimumSystemVersion = minimumSystemVersion
        self.autoUpdates = autoUpdates; self.isDeprecated = isDeprecated; self.isOpenSource = isOpenSource
        self.license = license; self.caveats = caveats; self.editorsNote = editorsNote; self.installs30d = installs30d
        self.appArtifacts = appArtifacts; self.dependencies = dependencies
        self.hasDeepUninstall = hasDeepUninstall; self.offers = offers
        self.isCommandLine = isCommandLine ?? (kind == .formula)
        self.addedDate = addedDate; self.declaredLeftovers = declaredLeftovers; self.repository = repository
        self.searchText = searchText ?? CatalogApp.makeSearchText(
            name: name, token: id.token, subtitle: subtitle, summary: summary, tags: [], developer: developer)
    }

    public static func makeSearchText(name: String, token: String, subtitle: String?, summary: String?, tags: [String], developer: String?) -> String {
        [name, token, subtitle ?? "", summary ?? "", tags.joined(separator: " "), developer ?? ""]
            .joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

public enum ChartKind: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Most installed Mac apps (Homebrew analytics `cask-install`, without the casks that have no app).
    case topCasks
    /// Most installed command line tools: formulae installed on request (`install-on-request`) and the casks
    /// without an app. Expert mode only.
    case topFormulae
    /// Mac apps whose share of installs grew the most (30d share vs 365d share).
    case trending
    public var id: String { rawValue }

    /// The side of the store the chart ranks (`CatalogApp.listedKind`).
    public var packageKind: PackageKind {
        switch self {
        case .topCasks, .trending: .cask
        case .topFormulae: .formula
        }
    }

    /// The chart of the most installed packages of one side of the store.
    public static func top(_ kind: PackageKind) -> ChartKind {
        switch kind {
        case .cask: .topCasks
        case .formula: .topFormulae
        }
    }

    /// "Top Apps" ("Top Casks" in expert mode), "Top Formulae", "Trending".
    public func title(expert: Bool) -> String {
        switch self {
        case .topCasks, .topFormulae: "Top \(packageKind.noun(expert: expert).pluralTitle)"
        case .trending: "Trending"
        }
    }
}

/// Raw analytics row from formulae.brew.sh.
public struct AnalyticsEntry: Hashable, Codable, Sendable {
    public var id: AppID
    public var rank: Int
    public var count: Int
    /// Trending only: growth of install share (30d share ÷ 365d share). 1.8 = +80 %.
    public var growth: Double?
    public init(id: AppID, rank: Int, count: Int, growth: Double? = nil) {
        self.id = id; self.rank = rank; self.count = count; self.growth = growth
    }
}

// MARK: - Editorial

/// A shelf of hand-picked apps from the Hoppery catalog. The catalog's `style` key is ignored.
public struct EditorialCollection: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var appIDs: [AppID]
    /// Only show when command line tools are enabled.
    public var requiresFormulae: Bool

    public init(id: String, title: String, subtitle: String? = nil, appIDs: [AppID], requiresFormulae: Bool = false) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.appIDs = appIDs
        self.requiresFormulae = requiresFormulae
    }

    enum CodingKeys: String, CodingKey { case id, title, subtitle, appIDs = "apps", requiresFormulae }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        appIDs = try c.decodeIfPresent([AppID].self, forKey: .appIDs) ?? []
        requiresFormulae = try c.decodeIfPresent(Bool.self, forKey: .requiresFormulae) ?? false
    }
}

/// An editorial story from the Hoppery catalog. Discover takes its hero apps from the stories, in their order
/// (`appIDs`); the text and artwork fields mirror the catalog schema and aren't shown anywhere.
public struct FeaturedStory: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    /// Small uppercase label above the title, e.g. "NEW TO HOPPERY", "WORKFLOW".
    public var eyebrow: String
    public var title: String
    public var body: String?
    /// Apps featured in the story, in order.
    public var appIDs: [AppID]
    /// Optional artwork for the story.
    public var imageURL: URL?
    /// Optional hex color for the story, e.g. "#2B4C7E".
    public var tint: String?
    public var requiresFormulae: Bool

    public init(id: String, eyebrow: String, title: String, body: String? = nil, appIDs: [AppID], imageURL: URL? = nil, tint: String? = nil, requiresFormulae: Bool = false) {
        self.id = id; self.eyebrow = eyebrow; self.title = title; self.body = body; self.appIDs = appIDs
        self.imageURL = imageURL; self.tint = tint; self.requiresFormulae = requiresFormulae
    }

    enum CodingKeys: String, CodingKey { case id, eyebrow, title, body, appIDs = "apps", imageURL, tint, requiresFormulae }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        eyebrow = try c.decodeIfPresent(String.self, forKey: .eyebrow) ?? ""
        title = try c.decode(String.self, forKey: .title)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        appIDs = try c.decodeIfPresent([AppID].self, forKey: .appIDs) ?? []
        imageURL = try c.decodeIfPresent(URL.self, forKey: .imageURL)
        tint = try c.decodeIfPresent(String.self, forKey: .tint)
        requiresFormulae = try c.decodeIfPresent(Bool.self, forKey: .requiresFormulae) ?? false
    }
}
