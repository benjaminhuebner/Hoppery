//
//  AppCategory.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.07.26.
//

import Foundation

/// A browsable category. Open set: unknown raw values from remote catalogs decode fine
/// and are shown with a generic symbol, so new categories never break older clients.
public struct AppCategory: Hashable, Codable, Sendable, Identifiable, RawRepresentable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue.lowercased() }

    public var id: String { rawValue }
    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    // MARK: Known categories (Mac apps)
    public static let productivity = AppCategory(rawValue: "productivity")
    public static let developerTools = AppCategory(rawValue: "developer-tools")
    public static let design = AppCategory(rawValue: "design")
    public static let photoVideo = AppCategory(rawValue: "photo-video")
    public static let musicAudio = AppCategory(rawValue: "music-audio")
    public static let communication = AppCategory(rawValue: "communication")
    public static let browsers = AppCategory(rawValue: "browsers")
    public static let utilities = AppCategory(rawValue: "utilities")
    public static let security = AppCategory(rawValue: "security")
    public static let ai = AppCategory(rawValue: "ai")
    public static let writing = AppCategory(rawValue: "writing")
    public static let menuBar = AppCategory(rawValue: "menu-bar")
    public static let games = AppCategory(rawValue: "games")
    public static let entertainment = AppCategory(rawValue: "entertainment")
    public static let education = AppCategory(rawValue: "education")
    public static let finance = AppCategory(rawValue: "finance")
    public static let business = AppCategory(rawValue: "business")
    public static let networking = AppCategory(rawValue: "networking")
    // MARK: Known categories (command line tools)
    public static let shell = AppCategory(rawValue: "shell")
    public static let languages = AppCategory(rawValue: "languages")
    public static let databases = AppCategory(rawValue: "databases")
    public static let media = AppCategory(rawValue: "media")
    public static let other = AppCategory(rawValue: "other")

    /// Categories shown for Mac apps, in display order.
    public static let appCategories: [AppCategory] = [
        .productivity, .developerTools, .design, .photoVideo, .musicAudio, .communication,
        .browsers, .utilities, .menuBar, .security, .ai, .writing, .entertainment, .games,
        .education, .finance, .business, .networking,
    ]

    /// Categories shown for command line tools, in display order.
    public static let toolCategories: [AppCategory] = [
        .developerTools, .shell, .languages, .databases, .networking, .media, .security, .utilities,
    ]

    public var title: String {
        switch rawValue {
        case "productivity": String(localized: "Productivity", bundle: #bundle, comment: "Category.")
        case "developer-tools": String(localized: "Developer Tools", bundle: #bundle, comment: "Category.")
        case "design": String(localized: "Graphics & Design", bundle: #bundle, comment: "Category.")
        case "photo-video": String(localized: "Photo & Video", bundle: #bundle, comment: "Category.")
        case "music-audio": String(localized: "Music & Audio", bundle: #bundle, comment: "Category.")
        case "communication": String(localized: "Communication", bundle: #bundle, comment: "Category.")
        case "browsers": String(localized: "Browsers", bundle: #bundle, comment: "Category.")
        case "utilities": String(localized: "Utilities", bundle: #bundle, comment: "Category.")
        case "security": String(localized: "Privacy & Security", bundle: #bundle, comment: "Category.")
        case "ai": String(localized: "AI & Assistants", bundle: #bundle, comment: "Category.")
        case "writing": String(localized: "Writing & Notes", bundle: #bundle, comment: "Category.")
        case "menu-bar": String(localized: "Menu Bar", bundle: #bundle, comment: "Category.")
        case "games": String(localized: "Games", bundle: #bundle, comment: "Category.")
        case "entertainment": String(localized: "Entertainment", bundle: #bundle, comment: "Category.")
        case "education": String(localized: "Education", bundle: #bundle, comment: "Category.")
        case "finance": String(localized: "Finance", bundle: #bundle, comment: "Category.")
        case "business": String(localized: "Business", bundle: #bundle, comment: "Category.")
        case "networking": String(localized: "Networking & Cloud", bundle: #bundle, comment: "Category.")
        case "shell": String(localized: "Shell & Terminal", bundle: #bundle, comment: "Category.")
        case "languages": String(localized: "Languages & Runtimes", bundle: #bundle, comment: "Category.")
        case "databases": String(localized: "Databases", bundle: #bundle, comment: "Category.")
        case "media": String(localized: "Media Tools", bundle: #bundle, comment: "Category.")
        case "other": String(localized: "Other", bundle: #bundle, comment: "Category.")
        default: rawValue.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
        }
    }

    /// SF Symbol name.
    public var symbolName: String {
        switch rawValue {
        case "productivity": "checklist"
        case "developer-tools": "hammer"
        case "design": "paintpalette"
        case "photo-video": "camera.aperture"
        case "music-audio": "music.note"
        case "communication": "bubble.left.and.bubble.right"
        case "browsers": "globe"
        case "utilities": "wrench.and.screwdriver"
        case "security": "lock.shield"
        case "ai": "brain"
        case "writing": "pencil.and.scribble"
        case "menu-bar": "menubar.rectangle"
        case "games": "gamecontroller"
        case "entertainment": "play.tv"
        case "education": "graduationcap"
        case "finance": "chart.line.uptrend.xyaxis"
        case "business": "briefcase"
        case "networking": "network"
        case "shell": "terminal"
        case "languages": "curlybraces"
        case "databases": "cylinder.split.1x2"
        case "media": "film.stack"
        default: "square.grid.2x2"
        }
    }
}
