//
//  RepositoryScreenshots.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.09.26.
//

import Foundation

/// Picks the files of a repository that are likely app screenshots, for repositories whose README shows none: files
/// or folders named like screenshots, fastlane's (English ones only, when there are), and app pictures in image
/// folders such as `docs` or `assets`. Left out: icons, logos, badges, asset catalogs, tests, vendored code and
/// SwiftUI's "Preview Content". Strong matches first, then file order, dark-mode copies after light ones.
enum RepositoryScreenshots {
    static let maxCandidates = 12
    /// Smaller files are icons or thumbnails; larger ones long recordings.
    static let sizeRange = 12_000...10_000_000

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
    /// Path words (`ScreenshotHeuristics.pathWords`) of folders that never hold the app's screenshots.
    private static let excludedWords: Set<String> = [
        "test", "tests", "spec", "specs", "snapshot", "snapshots", "fixture", "fixtures", "mock", "mocks", "testdata",
        "node", "modules", "vendor", "pods", "carthage", "deps", "thirdparty", "third", "external", "sample", "samples",
        "example", "examples", "template", "templates", "font", "fonts", "emoji", "emojis", "sprite", "sprites",
        "texture", "textures", "wallpaper", "wallpapers", "background", "backgrounds", "cursor", "cursors",
        "flag", "flags", "sponsor", "sponsors", "donate", "social", "og", "card",
    ]
    /// Folders where a project keeps pictures of itself.
    private static let imageFolders: Set<String> = [
        "docs", "doc", "documentation", "assets", "asset", "images", "image", "img", "imgs", "media", "resources",
        "art", "artwork", "marketing", "press", "website", "site", "web", "static", "public", "github", "readme",
        "pictures", "pics", "graphics",
    ]
    private static let strongWords = ["screenshot", "screenshots", "screencap", "screencapture", "screengrab", "screens"]
    private static let mediumWords: Set<String> = ["preview", "previews", "showcase", "gallery", "demo", "hero", "overview",
                                                   "promo", "screen"]
    private static let appWords: Set<String> = ["app", "main", "window", "ui", "home", "light", "menu", "menubar", "settings", "preferences"]

    static func candidates(in entries: [GitHubClient.TreeEntry]) -> [String] {
        var scored: [(path: String, score: Int)] = []
        let hasEnglishFastlane = entries.contains { isFastlaneScreenshot($0.path) && isEnglish(fastlaneLocale(of: $0.path)) }
        for entry in entries where entry.type == "blob" {
            let path = entry.path
            let lower = path.lowercased()
            guard let ext = lower.split(separator: ".").last.map(String.init), imageExtensions.contains(ext) else { continue }
            if let size = entry.size, !sizeRange.contains(size) { continue }
            let components = lower.split(separator: "/").map(String.init)
            if components.contains(where: { $0.hasSuffix(".xcassets") || $0.hasSuffix(".appiconset") || $0 == "preview content" }) {
                continue
            }
            guard let url = URL(string: "https://raw.githubusercontent.com/o/r/HEAD/"
                                    + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)),
                  !ScreenshotHeuristics.isLikelyDecoration(url) else { continue }
            let words = ScreenshotHeuristics.pathWords(path)
            if words.contains(where: excludedWords.contains) { continue }

            var score = 0
            let letters = String(lower.filter(\.isLetter))
            if letters.contains("screenshot") || letters.contains("screencap") || letters.contains("screengrab")
                || words.contains(where: { strongWords.contains($0) }) {
                score += 10
            }
            if words.contains(where: mediumWords.contains) { score += 6 }
            if isFastlaneScreenshot(path) {
                // fastlane keeps one set per language: the English set, or the first one when there's none.
                let locale = fastlaneLocale(of: path)
                if hasEnglishFastlane, !isEnglish(locale) { continue }
                score += 4
            }
            let inImageFolder = components.dropLast().contains { component in
                imageFolders.contains(component.trimmingCharacters(in: CharacterSet(charactersIn: ".")))
            }
            if inImageFolder, words.contains(where: appWords.contains) { score += 4 }
            guard score >= 4 else { continue }
            if words.contains("dark") { score -= 2 }
            // Deep inside a source tree is less likely than near the top.
            score -= max(0, components.count - 4)
            scored.append((path, score))
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
            }
            .prefix(maxCandidates)
            .map(\.path)
    }

    private static func isFastlaneScreenshot(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("fastlane/screenshots/") || (lower.contains("fastlane/metadata/") && lower.contains("/screenshots/"))
    }

    /// "en-US" in `fastlane/screenshots/en-US/1.png`; nil for a set without a language folder.
    private static func fastlaneLocale(of path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let index = parts.firstIndex(where: { $0.lowercased() == "screenshots" || $0.lowercased() == "metadata" }),
              index + 1 < parts.count - 1 else { return nil }
        let candidate = parts[index + 1]
        return candidate.range(of: #"^[a-zA-Z]{2,3}([-_][a-zA-Z]{2,4})?$"#, options: .regularExpression) != nil ? candidate : nil
    }

    private static func isEnglish(_ locale: String?) -> Bool {
        guard let locale else { return true }
        return locale.lowercased().hasPrefix("en")
    }
}
