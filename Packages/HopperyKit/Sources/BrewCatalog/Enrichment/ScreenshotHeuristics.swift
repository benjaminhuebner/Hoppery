//
//  ScreenshotHeuristics.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.09.26.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Rules that tell app screenshots apart from badges, logos, icons and banners.
enum ScreenshotHeuristics {
    struct ImageInfo: Equatable, Sendable {
        /// Uniform type identifier, e.g. "public.png".
        var type: String
        var width: Int
        var height: Int
    }

    /// Path words that mark README decoration (shields, CI status, sponsor buttons, logos, icons, banners).
    static let readmeWords = ["badge", "shield", "travis", "codecov", "sponsor", "logo", "icon", "banner", "favicon",
                              "avatar"]
    /// Path words that mark a homepage social image as a logo rather than app imagery.
    static let logoWords = ["logo", "icon", "favicon", "avatar", "badge"]

    /// Hosts that only serve badges, charts, avatars or generated cards.
    private static let decorationHosts = [
        "shields.io", "badgen.net", "badge", "travis", "codecov", "coveralls", "circleci", "appveyor", "sponsor",
        "buymeacoffee", "ko-fi", "opencollective", "liberapay", "patreon", "paypal", "star-history", "contrib.rocks",
        "readme-stats", "sourcerer.io", "gitter.im", "weblate", "crowdin", "deepwiki", "snyk.io", "sonarcloud", "codeclimate",
        "fossa", "avatars.githubusercontent.com", "opengraph.githubassets.com", "github.githubassets.com",
    ]
    /// Words that end in a decoration word but aren't one.
    private static let falseFriends: Set<String> = ["silicon", "lexicon"]

    private static let readmeTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.webP.identifier, UTType.gif.identifier,
    ]
    private static let readmeMinimumWidth = 640
    private static let readmeAspect: ClosedRange<Double> = 1.1...2.4

    /// True for URLs that look like badges, logos, icons or banners (by host, path words or SVG). The owner, repository
    /// and branch of a raw GitHub URL (and the owner and repository of a `github.com/<owner>/<repo>/assets/…`
    /// attachment) aren't checked, so an app called "IconKit" keeps its screenshots.
    static func isLikelyDecoration(_ url: URL, words: [String] = readmeWords) -> Bool {
        let host = url.host()?.lowercased() ?? ""
        if decorationHosts.contains(where: host.contains) { return true }
        var components = url.path(percentEncoded: false).split(separator: "/")
        if host == "raw.githubusercontent.com" {
            components = Array(components.dropFirst(3))
        } else if host == "github.com" || host == "www.github.com", components.count > 3, components[2] == "assets" {
            components = Array(components.dropFirst(2))
        }
        let path = components.joined(separator: "/")
        if path.lowercased().hasSuffix(".svg") { return true }
        return pathWords(path).contains { word in
            !falseFriends.contains(word) && words.contains { word.hasPrefix($0) || word.hasSuffix($0) }
        }
    }

    /// Lower-cased words of a path, split at punctuation, digits and camel-case humps: "/img/AppIcon-1024.png" →
    /// ["img", "app", "icon", "png"].
    static func pathWords(_ path: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previousWasLower = false
        for character in path {
            guard character.isLetter else {
                if !current.isEmpty { words.append(current.lowercased()) }
                current = ""
                previousWasLower = false
                continue
            }
            if character.isUppercase, previousWasLower, !current.isEmpty {
                words.append(current.lowercased())
                current = ""
            }
            current.append(character)
            previousWasLower = character.isLowercase
        }
        if !current.isEmpty { words.append(current.lowercased()) }
        return words
    }

    /// Type and pixel size of the first frame. Works on a prefix of the file.
    static func imageInfo(of data: Data) -> ImageInfo? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return ImageInfo(type: type, width: width, height: height)
    }

    /// PNG, JPEG, WebP or GIF (first frame), at least 640 px wide, landscape between 1.1:1 and 2.4:1.
    static func isReadmeScreenshot(_ info: ImageInfo) -> Bool {
        guard readmeTypes.contains(info.type), info.width >= readmeMinimumWidth, info.height > 0 else { return false }
        return readmeAspect.contains(Double(info.width) / Double(info.height))
    }
}
