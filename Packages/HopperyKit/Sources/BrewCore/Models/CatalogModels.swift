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
/// Homebrew deprecated a package (it still installs and updates, for now) or disabled it (it no longer does).
public struct Retirement: Hashable, Codable, Sendable {
    /// Homebrew's reason, such as "discontinued" or "fails_gatekeeper_check".
    public var reason: String?
    public var isDisabled: Bool

    public init(reason: String?, isDisabled: Bool) {
        self.reason = reason?.isEmpty == true ? nil : reason
        self.isDisabled = isDisabled
    }

    /// macOS's Gatekeeper rejects it: the app isn't signed or notarized.
    public var failsGatekeeper: Bool { reason == "fails_gatekeeper_check" }
}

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
    /// Why and how far Homebrew retired it, when `isDeprecated`.
    public var retirement: Retirement?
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
    /// When Homebrew got the package's newest version, if that was within the last weeks (the Hoppery API's
    /// `updated.json`), for Recently Updated.
    public var updatedDate: Date?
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
    /// Hoppery's own cask, in its tap or any other. In Hoppery's tap the id tells, also before Homebrew described the
    /// cask; elsewhere the bundle id, which is often guessed from `zap`, else the app it installs.
    public var isHoppery: Bool {
        guard kind == .cask else { return false }
        if id == .hopperyCask { return true }
        if let bundleIdentifier { return bundleIdentifier == HopperyCode.appIdentifier }
        return appArtifacts.contains("Hoppery.app")
    }

    public init(
        id: AppID, kind: PackageKind, name: String, subtitle: String? = nil, summary: String? = nil,
        longDescription: String? = nil, developer: String? = nil, homepage: URL? = nil, version: String? = nil,
        iconURL: URL? = nil, screenshots: [URL] = [], categories: [AppCategory] = [],
        bundleIdentifier: String? = nil, minimumSystemVersion: String? = nil, autoUpdates: Bool = false,
        isDeprecated: Bool = false, isOpenSource: Bool? = nil, license: String? = nil, caveats: String? = nil,
        editorsNote: String? = nil, installs30d: Int? = nil, appArtifacts: [String] = [],
        dependencies: [String] = [], hasDeepUninstall: Bool = false, isCommandLine: Bool? = nil, addedDate: Date? = nil,
        updatedDate: Date? = nil, declaredLeftovers: [String] = [], offers: [SourceOffer] = [], searchText: String? = nil,
        repository: URL? = nil, retirement: Retirement? = nil
    ) {
        self.id = id; self.kind = kind; self.name = name; self.subtitle = subtitle; self.summary = summary
        self.longDescription = longDescription; self.developer = developer; self.homepage = homepage
        self.version = version; self.iconURL = iconURL; self.screenshots = screenshots; self.categories = categories
        self.bundleIdentifier = bundleIdentifier; self.minimumSystemVersion = minimumSystemVersion
        self.autoUpdates = autoUpdates; self.isDeprecated = isDeprecated; self.isOpenSource = isOpenSource
        self.retirement = retirement
        self.license = license; self.caveats = caveats; self.editorsNote = editorsNote; self.installs30d = installs30d
        self.appArtifacts = appArtifacts; self.dependencies = dependencies
        self.hasDeepUninstall = hasDeepUninstall; self.offers = offers
        self.isCommandLine = isCommandLine ?? (kind == .formula)
        self.addedDate = addedDate; self.updatedDate = updatedDate
        self.declaredLeftovers = declaredLeftovers; self.repository = repository
        self.searchText = searchText ?? CatalogApp.makeSearchText(
            name: name, token: id.token, subtitle: subtitle, summary: summary, tags: [], developer: developer)
    }

    public static func makeSearchText(name: String, token: String, subtitle: String?, summary: String?, tags: [String], developer: String?) -> String {
        [name, token, subtitle ?? "", summary ?? "", tags.joined(separator: " "), developer ?? ""]
            .joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

// MARK: - Charts

public enum ChartPeriod: String, Codable, Sendable, CaseIterable, Identifiable {
    case days30 = "30d"
    case days90 = "90d"
    case days365 = "365d"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .days30: String(localized: "30 Days", bundle: #bundle, comment: "Chart period.")
        case .days90: String(localized: "90 Days", bundle: #bundle, comment: "Chart period.")
        case .days365: String(localized: "Year", bundle: #bundle, comment: "Chart period: the last 365 days.")
        }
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
        case .topCasks:
            expert ? String(localized: "Top Casks", bundle: #bundle, comment: "Chart, expert mode.")
                : String(localized: "Top Apps", bundle: #bundle, comment: "Chart.")
        case .topFormulae:
            expert ? String(localized: "Top Formulae", bundle: #bundle, comment: "Chart, expert mode.")
                : String(localized: "Top Command Line Tools", bundle: #bundle, comment: "Chart.")
        case .trending: String(localized: "Trending", bundle: #bundle, comment: "Chart of the apps that grow fastest.")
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

public struct ChartEntry: Hashable, Sendable, Identifiable {
    public var app: CatalogApp
    public var rank: Int
    public var count: Int
    /// For trending: growth factor (e.g. 1.8 = share grew 80%).
    public var growth: Double?
    public var id: AppID { app.id }
    public init(app: CatalogApp, rank: Int, count: Int, growth: Double? = nil) {
        self.app = app; self.rank = rank; self.count = count; self.growth = growth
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
    /// Translations of `title` and `subtitle`, keyed by language.
    public var localizations: [String: CuratedText]?

    public init(id: String, title: String, subtitle: String? = nil, appIDs: [AppID], requiresFormulae: Bool = false,
                localizations: [String: CuratedText]? = nil) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.appIDs = appIDs
        self.requiresFormulae = requiresFormulae; self.localizations = localizations
    }

    enum CodingKeys: String, CodingKey { case id, title, subtitle, appIDs = "apps", requiresFormulae, localizations }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        appIDs = try c.decodeIfPresent([AppID].self, forKey: .appIDs) ?? []
        requiresFormulae = try c.decodeIfPresent(Bool.self, forKey: .requiresFormulae) ?? false
        localizations = try c.decodeIfPresent([String: CuratedText].self, forKey: .localizations)
    }
}

/// An app the Hoppery API features on Discover. The hero takes its apps from the stories, in their order
/// (`appIDs`); the text and artwork fields mirror the API and aren't shown anywhere.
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
    /// Translations of `eyebrow`, `title` and `body`, keyed by language.
    public var localizations: [String: CuratedText]?

    public init(id: String, eyebrow: String, title: String, body: String? = nil, appIDs: [AppID], imageURL: URL? = nil, tint: String? = nil, requiresFormulae: Bool = false,
                localizations: [String: CuratedText]? = nil) {
        self.id = id; self.eyebrow = eyebrow; self.title = title; self.body = body; self.appIDs = appIDs
        self.imageURL = imageURL; self.tint = tint; self.requiresFormulae = requiresFormulae
        self.localizations = localizations
    }

    enum CodingKeys: String, CodingKey {
        case id, eyebrow, title, body, appIDs = "apps", imageURL, tint, requiresFormulae, localizations
    }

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
        localizations = try c.decodeIfPresent([String: CuratedText].self, forKey: .localizations)
    }
}

// MARK: - Snapshot

/// Everything the store UI needs, merged and de-duplicated. Immutable value; rebuilt on refresh.
public struct CatalogSnapshot: Sendable {
    public var apps: [AppID: CatalogApp]
    /// Aliases → canonical ID (e.g. `app:org.mozilla.firefox` → `cask:firefox`).
    public var aliases: [AppID: AppID]
    public var stories: [FeaturedStory]
    public var collections: [EditorialCollection]
    /// Category → app IDs sorted by popularity.
    public var categoryIndex: [AppCategory: [AppID]]
    /// Raw analytics per chart kind and period.
    public var analytics: [ChartKind: [ChartPeriod: [AnalyticsEntry]]]
    public var generatedAt: Date

    public init(
        apps: [AppID: CatalogApp] = [:], aliases: [AppID: AppID] = [:], stories: [FeaturedStory] = [],
        collections: [EditorialCollection] = [], categoryIndex: [AppCategory: [AppID]] = [:],
        analytics: [ChartKind: [ChartPeriod: [AnalyticsEntry]]] = [:], generatedAt: Date = .distantPast
    ) {
        self.apps = apps; self.aliases = aliases; self.stories = stories; self.collections = collections
        self.categoryIndex = categoryIndex; self.analytics = analytics; self.generatedAt = generatedAt
    }

    public static let empty = CatalogSnapshot()

    public var isEmpty: Bool { apps.isEmpty }

    public func app(_ id: AppID) -> CatalogApp? {
        apps[id] ?? aliases[id].flatMap { apps[$0] }
    }
}

public enum LoadPhase: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// Extra, lazily fetched metadata for the detail page (iTunes, GitHub, homepage).
public struct AppEnrichment: Hashable, Sendable, Codable {
    public var iconURL: URL?
    public var screenshots: [URL]
    public var longDescription: String?
    public var developer: String?
    public var githubStars: Int?
    public var githubRepository: URL?
    public var latestReleaseNotes: String?
    public var latestReleaseDate: Date?
    public var appStoreURL: URL?
    public var sizeBytes: Int64?
    /// The GitHub release tag that `latestReleaseNotes` / `latestReleaseDate` belong to, as published (e.g. "v1.4.2").
    public var latestReleaseVersion: String?
    /// The GitHub README as a description, for apps without a curated or Mac App Store one; reduced to paragraphs,
    /// section titles, bullets and links (`ReadmeDescription`).
    public var readmeDescription: String?
    /// The homepage's social image (`og:image` / `twitter:image`) when it is one of `screenshots`. It stays in
    /// `screenshots`, but the product page never shows it: it is usually a share card repeating the icon.
    public var socialImage: URL?
    /// The app's published GitHub releases, newest first (drafts and pre-releases left out): the version history.
    public var releases: [AppRelease]

    public init(
        iconURL: URL? = nil, screenshots: [URL] = [], longDescription: String? = nil, developer: String? = nil,
        githubStars: Int? = nil, githubRepository: URL? = nil, latestReleaseNotes: String? = nil,
        latestReleaseDate: Date? = nil, appStoreURL: URL? = nil, sizeBytes: Int64? = nil,
        latestReleaseVersion: String? = nil, readmeDescription: String? = nil, releases: [AppRelease] = [],
        socialImage: URL? = nil
    ) {
        self.iconURL = iconURL; self.screenshots = screenshots; self.longDescription = longDescription
        self.developer = developer; self.githubStars = githubStars; self.githubRepository = githubRepository
        self.latestReleaseNotes = latestReleaseNotes; self.latestReleaseDate = latestReleaseDate
        self.appStoreURL = appStoreURL; self.sizeBytes = sizeBytes; self.latestReleaseVersion = latestReleaseVersion
        self.readmeDescription = readmeDescription
        self.releases = releases
        self.socialImage = socialImage
    }

    public static let empty = AppEnrichment()

    /// True when the latest GitHub release is `version` (a catalog or update version). A leading "v" on the tag and
    /// Homebrew's ",build" / "_revision" suffixes are ignored: tag "v1.4.2" matches "1.4.2,1234". False when either
    /// side is unknown.
    public func latestReleaseMatches(_ version: String?) -> Bool {
        guard var tag = latestReleaseVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty,
              let version = version.map(VersionComparator.marketing)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty else { return false }
        if tag.first == "v" || tag.first == "V" { tag.removeFirst() }
        guard !tag.isEmpty else { return false }
        return VersionComparator.compare(VersionComparator.marketing(tag), version) == .orderedSame
    }

    /// The Mac App Store page as a `macappstore://` link, which opens the App Store app on it instead of the
    /// browser. Nil when the app isn't on the Mac App Store.
    public var appStoreAppURL: URL? {
        guard let appStoreURL, appStoreURL.isWebURL else { return nil }
        guard var components = URLComponents(url: appStoreURL, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              host == "apps.apple.com" || host == "itunes.apple.com" else { return appStoreURL }
        components.scheme = "macappstore"
        components.query = nil
        return components.url ?? appStoreURL
    }
}

/// One published release of an app (a GitHub release), for the product page's version history.
public struct AppRelease: Hashable, Sendable, Codable, Identifiable {
    /// The tag as published, e.g. "v1.4.2".
    public var tag: String
    /// The release's title when it says more than the tag ("Stats 2.11"), else nil.
    public var name: String?
    public var date: Date?
    /// GitHub Markdown, shortened to a few thousand characters.
    public var notes: String?
    /// The release's page on GitHub.
    public var url: URL?

    public var id: String { tag }

    public init(tag: String, name: String? = nil, date: Date? = nil, notes: String? = nil, url: URL? = nil) {
        self.tag = tag; self.name = name; self.date = date; self.notes = notes; self.url = url
    }

    /// The version the release names: the tag without a leading "v" or "release-" ("v1.4.2" → "1.4.2"). A tag without
    /// a digit ("stable") gives the title instead, when that has one.
    public var version: String {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["release-", "release_", "release/", "version-", "version"] where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            break
        }
        if text.first == "v" || text.first == "V", text.dropFirst().first?.isNumber == true { text.removeFirst() }
        if !text.contains(where: \.isNumber), let name, name.contains(where: \.isNumber) { return name }
        return text.isEmpty ? tag : text
    }
}
