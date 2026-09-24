//
//  UninstallOwnership.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.09.26.
//

import Foundation

/// The folders Hoppery may clean up after an app: the roots BrewUninstall's path validator accepts.
public enum UninstallLocations {
    /// `~/Library/<folder>` roots.
    public static let userLibraryFolders = [
        "Application Support", "Application Scripts", "Caches", "Containers", "Group Containers", "Preferences",
        "Saved Application State", "HTTPStorages", "WebKit", "Cookies", "Logs", "LaunchAgents", "PreferencePanes",
        "QuickLook", "Services", "Screen Savers", "Spotlight", "Internet Plug-Ins",
        "Audio/Plug-Ins/Components", "Audio/Plug-Ins/HAL",
    ]
    /// `/Library/<folder>` roots.
    public static let systemLibraryFolders = [
        "Application Support", "Caches", "LaunchAgents", "LaunchDaemons", "Logs", "Preferences", "PrivilegedHelperTools",
        "PreferencePanes", "QuickLook", "Screen Savers", "Spotlight", "Internet Plug-Ins", "Input Methods",
        "Audio/Plug-Ins/Components", "Audio/Plug-Ins/HAL",
    ]
    /// Extra home-relative roots used when scanning for leftovers (XDG-style folders of cross-platform apps).
    public static let leftoverHomeFolders = [".config", ".cache", ".local/share", ".local/state"]
}

/// Decides whether a file name or a cask's wildcard names an app, and which names are macOS's own.
///
/// A name is the app's when it contains the bundle id on label boundaries or the app name as whole words (at least
/// 4 letters and digits, so "Note" doesn't name "Evernote"). `isProtected` names are Apple's or macOS's and never an
/// app's. A rule on names only: it never touches the file system.
public struct UninstallOwnership: Sendable, Hashable {
    public var bundleIdentifier: String?
    public var appName: String
    /// Names containing the vendor prefix (`com.example` of `com.example.app`) count too. Only for listing leftovers
    /// (`LeftoverScanner`); the user decides what is removed.
    public var listsUnverifiedVendor: Bool

    public init(bundleIdentifier: String?, appName: String, listsUnverifiedVendor: Bool = false) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.listsUnverifiedVendor = listsUnverifiedVendor
    }

    // MARK: Names

    /// Whether a file or folder name (or a literal part of a wildcard) names this app.
    public func ownsName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if identifierTokens.contains(where: { Self.contains(lower, token: $0) }) { return true }
        if let nameToken, Self.containsWords(name, token: nameToken) { return true }
        return false
    }

    /// Whether a wildcard's literal text names this app: one of its literal runs has to.
    public func ownsPattern(_ pattern: String) -> Bool {
        pattern.split(whereSeparator: { $0 == "*" || $0 == "?" })
            .contains { ownsName(String($0)) }
    }

    // MARK: Tokens

    /// The bundle id, lower-cased, when it is a well-formed reverse-DNS id.
    private var id: String? {
        guard let id = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty,
              Self.isWellFormedIdentifier(id) else { return nil }
        return id
    }

    /// Lower-cased tokens matched on label boundaries: bundle id, vendor prefix (only when `listsUnverifiedVendor`).
    public var identifierTokens: [String] {
        var tokens: [String] = []
        if let id {
            tokens.append(id)
            if listsUnverifiedVendor, let vendor = Self.vendorToken(of: id) { tokens.append(vendor) }
        }
        return tokens
    }

    /// The app name reduced to lower-case letters and digits, when that's distinctive enough (4+ characters).
    var nameToken: String? {
        var name = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".app") { name.removeLast(4) }
        let reduced = Self.reduced(name)
        return reduced.count >= 4 ? reduced : nil
    }

    /// "com.example" for "com.example.app"; for a shared code host the account is part of it ("com.github.user"),
    /// and a 3-component id there has none. Never Apple's.
    static func vendorToken(of id: String) -> String? {
        let parts = id.split(separator: ".")
        guard parts.count >= 3 else { return nil }
        var vendor = parts.prefix(2).joined(separator: ".")
        if sharedHostPrefixes.contains(vendor) {
            guard parts.count >= 4 else { return nil }
            vendor = parts.prefix(3).joined(separator: ".")
        }
        return vendor == "com.apple" || vendor.hasPrefix("com.apple.") ? nil : vendor
    }

    /// Vendor prefixes that many unrelated developers share (code hosts). An id below one of them says nothing
    /// about who made it: `com.github.tool` and `com.github.GitHubClient` are different vendors.
    static let sharedHostPrefixes: Set<String> = [
        "com.github", "io.github", "org.github", "com.gitlab", "io.gitlab", "com.bitbucket", "org.bitbucket", "io.bitbucket",
        "org.sourceforge", "net.sourceforge", "com.sourceforge", "com.googlecode", "org.codeberg", "page.codeberg",
        "io.codeberg", "com.sourcehut", "com.heroku", "app.netlify", "app.vercel",
    ]

    static func reduced(_ value: String) -> String {
        String(value.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// `token` occurs in `name` with no letter or digit right before or after it.
    static func contains(_ name: String, token: String) -> Bool {
        guard !token.isEmpty else { return false }
        func isWordCharacter(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } ?? false }
        var searchRange = name.startIndex..<name.endIndex
        while let found = name.range(of: token, range: searchRange) {
            let before = found.lowerBound == name.startIndex ? nil : name[name.index(before: found.lowerBound)]
            let after = found.upperBound == name.endIndex ? nil : name[found.upperBound]
            if !isWordCharacter(before), !isWordCharacter(after) { return true }
            searchRange = name.index(after: found.lowerBound)..<name.endIndex
        }
        return false
    }

    /// Whether `name` spells `token` (lower-case letters and digits, as `reduced`) with whole words: the match starts
    /// at the start of `name` or after a character that isn't a letter or digit, never inside a word ("Evernote"
    /// doesn't name "Note", "OneNote" neither), and ends where a word ends: before such a character, at the end, or
    /// where a new word begins ("TonearmDriver", "Tonearm2", but not "Outline" for "Out"). Spaces and punctuation
    /// inside the match are skipped, so "Visual Studio Code" and "visual-studio-code" spell "visualstudiocode".
    static func containsWords(_ name: String, token: String) -> Bool {
        guard !token.isEmpty else { return false }
        let parts = words(of: name)
        for start in parts.indices where parts[start].followsSeparator {
            var spelled = ""
            for word in parts[start...] {
                spelled += word.text.lowercased()
                if spelled == token { return true }
                guard spelled.count < token.count, token.hasPrefix(spelled) else { break }
            }
        }
        return false
    }

    /// The words of a name: runs of letters and digits, split at every other character, where lower case turns to
    /// upper case ("Tonearm|Driver"), before the last capital of an acronym ("HTML|Parser") and between letters and
    /// digits ("Tonearm|2"). `followsSeparator` is true for the first word and for each word after a non-word character.
    private static func words(of name: String) -> [(text: String, followsSeparator: Bool)] {
        var words: [(text: String, followsSeparator: Bool)] = []
        var current = ""
        var followsSeparator = true
        let characters = Array(name)
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append((current, followsSeparator)) }
                current = ""
                followsSeparator = true
                continue
            }
            if let previous = current.last {
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let startsWord = (previous.isLowercase && character.isUppercase)
                    || (previous.isUppercase && character.isUppercase && next?.isLowercase == true)
                    || previous.isNumber != character.isNumber
                if startsWord {
                    words.append((current, followsSeparator))
                    current = ""
                    followsSeparator = false
                }
            }
            current.append(character)
        }
        if !current.isEmpty { words.append((current, followsSeparator)) }
        return words
    }

    // MARK: Protected names

    /// Folders and files that belong to macOS or to the user, never to a third-party app.
    static let protectedNames: Set<String> = [
        "apple", "com.apple", "addressbook", "callhistorydb", "callhistorytransactions", "clouddocs", "cloudkit",
        "crashreporter", "diagnosticreports", "dock", "fileprovider", "icloud", "keychains", "knowledge", "mobilesync",
        "syncservices", "systemconfiguration",
    ]

    /// A path component that is Apple's (`com.apple.…`, `group.com.apple.…`) or a protected system folder.
    public static func isProtected(_ component: String) -> Bool {
        let name = component.lowercased()
        return protectedNames.contains(name) || ("." + name).contains(".com.apple.")
    }

    // MARK: Reverse-DNS identifiers

    /// Letters, digits, `.`, `-`, `_`; at least two components; no empty components; 3 to 255 characters.
    public static func isWellFormedIdentifier(_ value: String) -> Bool {
        guard (3...255).contains(value.count) else { return false }
        let allowed = value.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "." || $0 == "-" || $0 == "_"
        }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return allowed && parts.count >= 2 && !parts.contains { $0.isEmpty }
    }
}
