//
//  HomebrewNormalizer.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.07.26.
//

import BrewCore
import Foundation

/// Normalized cask or formula index as cached on disk.
struct PackageIndex: Codable, Sendable, Hashable {
    var packages: [HomebrewPackage]
    /// Renamed tokens (`old_tokens`, formula `oldnames` and `aliases`) → current token.
    var renamed: [String: String]

    static let empty = PackageIndex(packages: [], renamed: [:])
}

/// Turns raw formulae.brew.sh JSON into `HomebrewPackage` values.
enum HomebrewNormalizer {
    /// Casks that can show up in the store (no fonts, nothing disabled, nothing Linux-only).
    static func decodeCasks(_ data: Data) throws -> PackageIndex {
        let raw = try JSONDecoder.brew.decode([Lenient<RawCask>].self, from: data)
        var packages: [HomebrewPackage] = []
        packages.reserveCapacity(raw.count)
        var renamed: [String: String] = [:]
        for case let cask? in raw.lazy.map(\.value) where !cask.isFont && !cask.disabled && !cask.linuxOnly {
            packages.append(normalize(cask))
            for old in cask.oldTokens where old != cask.token { renamed[old] = cask.token }
        }
        return PackageIndex(packages: packages, renamed: renamed)
    }

    /// Installable formulae (nothing disabled, nothing Linux-only).
    static func decodeFormulae(_ data: Data) throws -> PackageIndex {
        let raw = try JSONDecoder.brew.decode([Lenient<RawFormula>].self, from: data)
        var packages: [HomebrewPackage] = []
        packages.reserveCapacity(raw.count)
        var renamed: [String: String] = [:]
        for case let formula? in raw.lazy.map(\.value) where !formula.disabled && !formula.requiresLinux {
            packages.append(normalize(formula))
            for old in formula.oldNames + formula.aliases where old != formula.name { renamed[old] = formula.name }
        }
        return PackageIndex(packages: packages, renamed: renamed)
    }

    // MARK: Casks

    static func normalize(_ cask: RawCask) -> HomebrewPackage {
        var kinds: [String] = []
        var appArtifacts: [String] = []
        var zapPaths: [String] = []
        var zapTrash: [String] = []
        var quit: [String] = []

        for artifact in cask.artifacts {
            guard let kind = artifact.kind else { continue }
            if !kinds.contains(kind) { kinds.append(kind) }
            switch kind {
            case "app", "suite":
                // The `target` is the name in /Applications (`{"target": "Thorium Browser.app"}`), else the source.
                let renamedTarget = artifact.stanzas.compactMap { $0["target"]?.values.first }.first
                if let name = (artifact.target ?? renamedTarget ?? artifact.strings.first).map(lastPathComponent),
                   !name.isEmpty, !appArtifacts.contains(name) {
                    appArtifacts.append(name)
                }
            case "zap":
                let trash = artifact.values("trash")
                zapTrash += trash
                // Only `trash`: `rmdir` entries are shared vendor folders (~/Library/Application Support/Google)
                // that must never be offered for the Trash.
                for path in trash where !zapPaths.contains(path) {
                    zapPaths.append(path)
                }
            case "uninstall":
                for id in artifact.values("quit") where isPlausibleBundleID(id) && !quit.contains(id) {
                    quit.append(id)
                }
            default:
                break
            }
        }

        return HomebrewPackage(
            token: cask.token,
            kind: .cask,
            names: cask.names.compactMap(\.nonBlank),
            desc: plainDescription(cask.desc),
            homepage: URL(lenient: cask.homepage),
            version: cask.version?.nonBlank,
            autoUpdates: cask.autoUpdates,
            isDeprecated: cask.deprecated,
            isDisabled: cask.disabled,
            deprecationReason: cask.deprecationReason?.nonBlank,
            caveats: cask.caveats?.nonBlank,
            appArtifacts: appArtifacts,
            bundleIdentifiers: BundleIDHeuristics.rank(quit: quit, zapTrash: zapTrash, appNames: appArtifacts, token: cask.token),
            minimumMacOS: minimumMacOS(cask.macOSRequirement),
            downloadURL: URL(lenient: cask.url),
            hasZap: kinds.contains("zap"),
            artifactKinds: kinds,
            skipsChecksum: cask.sha256 == "no_check",
            zapPaths: zapPaths,
            quitBundleIdentifiers: quit
        )
    }

    /// `{">=": ["13"]}` → "13"; `{"==": ["11", "12", …]}` → the lowest listed version.
    static func minimumMacOS(_ requirement: [String: StringList]) -> String? {
        if let atLeast = requirement[">="]?.values.first?.nonBlank { return atLeast }
        if let exact = requirement["=="]?.values.compactMap(\.nonBlank), !exact.isEmpty {
            return exact.min { VersionComparator.compare($0, $1) == .orderedAscending }
        }
        if let above = requirement[">"]?.values.first?.nonBlank { return above }
        return nil
    }

    // MARK: Formulae

    static func normalize(_ formula: RawFormula) -> HomebrewPackage {
        HomebrewPackage(
            token: formula.name,
            kind: .formula,
            names: [formula.name],
            desc: plainDescription(formula.desc),
            homepage: URL(lenient: formula.homepage),
            version: formula.stableVersion?.nonBlank,
            isDeprecated: formula.deprecated,
            isDisabled: formula.disabled,
            caveats: formula.caveats?.nonBlank,
            minimumMacOS: formula.minimumMacOS,
            license: formula.license?.nonBlank,
            dependencies: formula.dependencies,
            downloadURL: URL(lenient: formula.stableURL)
        )
    }

    // MARK: Descriptions

    /// Words in a `desc` that only speak about price or license ("Free and open-source web browser").
    private static let priceAndLicenseWords = ["100% free", "open-source", "open source", "opensource", "license-free", "license free", "freeware", "free"]
    private static let openSourceWords: Set<String> = ["open-source", "open source", "opensource"]
    /// After "free", these mean another sense ("Free up disk space") or that it doesn't precede what it describes
    /// ("free to use", "free of ads"); the words then stay.
    private static let otherSensesOfFree: Set<String> = ["up", "space", "disk", "memory", "of", "to", "for", "from", "as", "in", "with"]
    /// After "open source", these name something else: the OSINT term or the license itself.
    private static let otherSensesOfOpenSource: Set<String> = ["intelligence", "license", "licence", "licenses", "licences", "licensed"]
    /// Words before "licensed" that only name the license ("freely-licensed", "BSD-style licensed").
    private static let licenseKinds: Set<String> = ["freely", "permissively", "gpl", "lgpl", "agpl", "mit", "bsd", "bsd-style", "mit-style", "apache", "mpl"]
    /// Words that join price and license words into one run ("free and open source", "free & open-source").
    private static let conjunctions: Set<String> = ["and", "&", "or"]
    /// Words after which a lone "free" is one adjective among others ("Powerful free data recovery utility"), not
    /// the end of a compound ("Effort free video editing").
    private static let determiners: Set<String> = ["a", "an", "another", "the"]
    private static let plainAdjectives: Set<String> = ["simple", "small", "fast", "secure", "modern", "minimal", "tiny", "easy", "quick", "clean", "basic", "great", "good"]
    private static let adjectiveEndings = ["ful", "ive", "ous", "ible", "able", "weight"]
    /// A rest that only names a variant gets "Community" in front ("Open-source edition of PyCharm").
    private static let variantOf = ["edition of ", "build of ", "version of "]
    /// Price words inside a text that go together ("Catalogue of free and commercial apps").
    private static let pricePairs = ["free and commercial ", "free and paid ", "free or paid "]
    /// Words that stay lower case in a title ("Video Editor for Mac").
    private static let minorWords: Set<String> = ["a", "an", "the", "and", "or", "nor", "but", "for", "of", "to", "in", "on", "at", "by", "with", "from", "into", "via", "vs", "&"]

    /// Homebrew's `desc` without price and license words, since it is the subtitle of apps without a curated entry
    /// ("Open-source video editor" → "Video editor"). Other senses ("Free up disk space", "FreeBSD", "Open source
    /// intelligence") and names ("ProjectDiscovery's Open Source Tool Manager") stay. Nil when nothing else is left.
    static func plainDescription(_ desc: String?) -> String? {
        guard let text = desc?.nonBlank else { return nil }
        guard let withoutLeading = droppingLeadingWords(text) else { return nil }
        let withoutNote = droppingTrailingLicense(withoutLeading)
        // Fast path: most texts contain none of the words.
        let lowercased = withoutNote.lowercased()
        guard lowercased.contains("free") || lowercased.contains("open") || lowercased.contains("licen") else { return withoutNote }
        return droppingWordsInsideText(droppingFromLeadingSeries(withoutNote))
    }

    /// The text without the price and license words it starts with, the rest capitalized; nil when nothing is left.
    private static func droppingLeadingWords(_ text: String) -> String? {
        var rest = text[...]
        var lastRemoved: String?
        while let match = leadingPriceOrLicenseWord(rest) {
            lastRemoved = match.word
            rest = droppingConnectors(match.after)
        }
        guard let lastRemoved else { return text }
        guard let first = rest.first else { return nil }
        // "Free (GNU) replacement for …" → "GNU replacement for …".
        if lastRemoved == "free", first == "(", let close = rest.firstIndex(of: ")") {
            let inner = rest[rest.index(after: rest.startIndex)..<close]
            let after = rest[rest.index(after: close)...]
            if !inner.isEmpty, inner.allSatisfy(\.isLetter), after.first == " " { return String(inner) + after }
        }
        guard first.isLetter || first.isNumber else { return text }
        let firstWord = rest.prefix { !$0.isWhitespace }
        if firstWord.hasSuffix(":") { return text }
        if lastRemoved == "free", otherSensesOfFree.contains(firstWord.lowercased()) { return text }
        // "Freeware that manages photos" → "App that manages photos".
        if lastRemoved == "freeware", ["that", "which"].contains(firstWord.lowercased()) { return "App " + rest }
        if openSourceWords.contains(lastRemoved), let variant = variantOf.first(where: { rest.lowercased().hasPrefix($0) }) {
            return "Community " + variant + rest.dropFirst(variant.count)
        }
        // "android assistant" → "Android assistant"; "macOS menu bar app" and "m3u, m3u8 player" keep their spelling.
        if first.isLowercase, !firstWord.dropFirst().contains(where: { $0.isUppercase || $0.isNumber }) {
            return first.uppercased() + rest.dropFirst()
        }
        return sentenceCased(rest, after: text[..<rest.startIndex]) ?? String(rest)
    }

    /// Puts a title-case rest in sentence case once title-case words before it were removed ("Free Internet Radio" →
    /// "Internet radio"). Words with another capital or a digit keep their spelling ("2D", "IDE"); nil when either
    /// part isn't title case, since the capitals may then belong to names.
    private static func sentenceCased(_ rest: Substring, after removed: Substring) -> String? {
        guard rest.contains(" "), isTitleCase(removed), isTitleCase(rest) else { return nil }
        var words = rest.components(separatedBy: " ")
        for index in words.indices.dropFirst() {
            let word = words[index]
            guard let first = word.first, first.isUppercase,
                  !word.dropFirst().contains(where: { $0.isUppercase || $0.isNumber }) else { continue }
            words[index] = first.lowercased() + word.dropFirst()
        }
        return words.joined(separator: " ")
    }

    /// Every word but articles, conjunctions and short prepositions starts with a capital ("Video Editor for Mac");
    /// the parts of a hyphenated word count on their own ("Zanzibar-inspired" isn't).
    private static func isTitleCase(_ text: Substring) -> Bool {
        var sawWord = false
        for part in text.split(whereSeparator: { " -/,".contains($0) }) {
            guard let first = part.first, first.isLetter, !minorWords.contains(part.lowercased()) else { continue }
            guard first.isUppercase else { return false }
            sawWord = true
        }
        return sawWord
    }

    /// Drops price and license words, with their commas and "and", from the comma-separated words a text starts with:
    /// "Offline, open-source, document manager" → "Offline document manager". A leading one is left to
    /// `droppingLeadingWords`.
    private static func droppingFromLeadingSeries(_ text: String) -> String {
        var series: [(word: Substring, separator: Substring)] = []
        var rest = text[...]
        var removedAny = false
        var removedSinceLastKept = false
        while true {
            if let match = leadingPriceOrLicenseWord(rest) {
                guard !series.isEmpty else { return text }
                guard let separator = seriesSeparator(after: match.after) else { break }
                removedAny = true
                removedSinceLastKept = true
                rest = match.after.dropFirst(separator.count)
                continue
            }
            let word = rest.prefix { !$0.isWhitespace && $0 != "," && $0 != "/" }
            guard !word.isEmpty, let separator = seriesSeparator(after: rest.dropFirst(word.count)) else { break }
            series.append((word, separator))
            removedSinceLastKept = false
            rest = rest.dropFirst(word.count + separator.count)
        }
        guard let last = series.last else { return text }

        // After the series come the words its last adjective belongs to ("open-source platform for …").
        var head = rest
        if let match = leadingPriceOrLicenseWord(head), match.after.first?.isWhitespace == true {
            let after = match.after.drop(while: \.isWhitespace)
            if !after.isEmpty, match.word != "free" || !otherSensesOfFree.contains(after.prefix(while: \.isLetter).lowercased()) {
                head = after
                removedAny = true
                removedSinceLastKept = true
            }
        }
        guard removedAny else { return text }

        var result = ""
        for item in series.dropLast() { result += item.word + item.separator }
        // The last adjective left now stands right before its words.
        return result + last.word + (removedSinceLastKept ? " " : last.separator) + head
    }

    /// What joins two words of a series: a comma (an "and" or "or" may follow it), a slash, or " and ".
    private static func seriesSeparator(after text: Substring) -> Substring? {
        if text.first == "/" { return text.prefix(1) }
        if text.first == "," {
            var end = 1 + text.dropFirst().prefix(while: { $0 == " " }).count
            if let conjunction = ["and ", "or "].first(where: { text.dropFirst(end).hasPrefix($0) }) {
                end += conjunction.count
            }
            return text.count > end ? text.prefix(end) : nil
        }
        if text.hasPrefix(" and "), text.count > 5 { return text.prefix(5) }
        return nil
    }

    /// Drops price and license adjectives inside the text, joined ones as one run: "A free and open-source web
    /// browser" → "A web browser". A run after a comma goes with the comma, except before "alternative" or "project".
    /// Left whole: unhyphenated "Open Source" (a name), a run next to a conjunction whose other side stays (it would
    /// dangle), and a lone "free" after a noun ("Ad free") or not before what it describes ("free to use").
    private static func droppingWordsInsideText(_ text: String) -> String {
        var words = text.components(separatedBy: " ")
        var index = 1
        while index < words.count {
            var start = index
            var end = index
            var isPricePair = false
            var onlyFree = false
            if index + 2 < words.count, pricePairs.contains("\(words[index]) \(words[index + 1]) \(words[index + 2]) ") {
                end = index + 3
                isPricePair = true
            } else if let run = priceOrLicenseRun(in: words, at: index) {
                end = index + run.length
                onlyFree = run.onlyFree
                // "a 100% free tool": the "100%" goes with it.
                if start >= 2, words[start - 1] == "100%" { start -= 1 }
            }
            guard end > index, end < words.count, let nextFirst = words[end].first,
                  nextFirst.isLetter || nextFirst.isNumber || nextFirst == ".",
                  !conjunctions.contains(words[end].lowercased()) else {
                index += 1
                continue
            }
            let next = words[end].prefix { $0.isLetter }.lowercased()
            let previous = words[start - 1]
            let afterComma = previous.count > 1 && previous.hasSuffix(",")
            let keeps = previous.isEmpty || previous.last.map({ ".:;".contains($0) }) == true
                || conjunctions.contains(previous.lowercased())
                || (!isPricePair && !onlyFree && otherSensesOfOpenSource.contains(next))
                || (onlyFree && (otherSensesOfFree.contains(next) || !(afterComma || describesWhatFollows(previous))))
            if keeps {
                index += 1
                continue
            }
            words.removeSubrange(start..<end)
            if afterComma, !["alternative", "project"].contains(next) { words[start - 1].removeLast() }
            words[start - 1] = article(words[start - 1], agreeingWith: words[start])
            index = start
        }
        return words.joined(separator: " ")
    }

    /// The run of price and license words at `index`, joined by conjunctions: its length, and whether it is only
    /// "free".
    private static func priceOrLicenseRun(in words: [String], at index: Int) -> (length: Int, onlyFree: Bool)? {
        var end = index
        var onlyFree = true
        while let unit = priceOrLicenseUnit(in: words, at: end) {
            onlyFree = onlyFree && unit.isFree
            end += unit.length
            guard end + 1 < words.count, conjunctions.contains(words[end].lowercased()),
                  priceOrLicenseUnit(in: words, at: end + 1) != nil else { break }
            end += 1
        }
        return end > index ? (end - index, onlyFree) : nil
    }

    /// One price or license adjective at `index`: "free", "open-source" (also "Open-Source"), "open source" in lower
    /// case, "free/open-source", "GPL-licensed", "BSD-style licensed".
    private static func priceOrLicenseUnit(in words: [String], at index: Int) -> (length: Int, isFree: Bool)? {
        // Fast path: every unit starts with the first letter of "free", "open" or one of `licenseKinds`.
        guard index < words.count, let initial = words[index].first, "fFoOpPgGlLaAmMbB".contains(initial) else { return nil }
        let word = words[index]
        if word == "free" { return (1, true) }
        let lowercased = word.lowercased()
        if lowercased == "open-source" || word == "opensource" { return (1, false) }
        if word == "open", index + 1 < words.count, words[index + 1] == "source" { return (2, false) }
        if word.contains("/") {
            let parts = word.split(separator: "/")
            if parts.count > 1, parts.allSatisfy({ ["free", "open-source", "opensource"].contains($0.lowercased()) }) {
                return (1, false)
            }
        }
        for suffix in ["-licensed", "-licenced"] where lowercased.hasSuffix(suffix) {
            if licenseKinds.contains(String(lowercased.dropLast(suffix.count))) { return (1, false) }
        }
        if licenseKinds.contains(lowercased), index + 1 < words.count, ["licensed", "licenced"].contains(words[index + 1]) {
            return (2, false)
        }
        return nil
    }

    /// Whether a lone "free" after `word` is one adjective among others: after an article or an adjective
    /// ("Powerful", "another"), not after a noun ("Ad free").
    private static func describesWhatFollows(_ word: String) -> Bool {
        let word = word.lowercased()
        if determiners.contains(word) || plainAdjectives.contains(word) { return true }
        return adjectiveEndings.contains { word.hasSuffix($0) && word.count > $0.count + 2 }
    }

    /// The article fitted to the new next word ("an open source chat server" → "a chat server"). Unchanged before a
    /// word in capitals ("an SSH client") or starting with "u" ("a universal app").
    private static func article(_ word: String, agreeingWith next: String) -> String {
        guard ["a", "A", "an", "An"].contains(word), let first = next.first,
              next.count < 2 || next != next.uppercased() else { return word }
        let isCapital = word.first == "A"
        if word.count == 2, !"aeiouAEIOU".contains(first) { return isCapital ? "A" : "a" }
        if word.count == 1, "aeioAEIO".contains(first) { return isCapital ? "An" : "an" }
        return word
    }

    /// Drops a license named at the end together with what introduces it: "… released under GPL", "…, GPL v3".
    private static func droppingTrailingLicense(_ text: String) -> String {
        // Fast path: only the last word is looked at for texts that don't end in a license.
        let lastWord = text[(text.lastIndex(of: " ").map(text.index(after:)) ?? text.startIndex)...]
        guard let last = lastWord.first, last == "v" || last.isNumber || (last.isUppercase && isLicenseName(String(lastWord))) else {
            return text
        }
        var words = text.components(separatedBy: " ")
        if words.count > 3, isLicenseName(words[words.count - 2]),
           words[words.count - 1].drop(while: { $0 == "v" }).allSatisfy({ $0.isNumber || $0 == "." }) {
            words.removeLast()
        }
        guard words.count > 2, let last = words.last, isLicenseName(last) else { return text }
        words.removeLast()
        if words.last == "the" { words.removeLast() }
        if words.count > 2, words.suffix(2) == ["released", "under"] || words.suffix(2) == ["licensed", "under"] {
            words.removeLast(2)
        } else if let previous = words.last, previous.count > 1, previous.hasSuffix(",") {
            words[words.count - 1].removeLast()
        } else {
            return text
        }
        return words.joined(separator: " ")
    }

    private static func isLicenseName(_ word: String) -> Bool {
        ["GPL", "LGPL", "AGPL", "MIT", "BSD", "MPL", "Apache"].contains(word)
            || (["GPLv", "LGPLv", "AGPLv"].contains { word.hasPrefix($0) } && word.last?.isNumber == true)
    }

    /// The price or license word `text` starts with, ignoring case, and the text after it. Only a whole word counts
    /// ("Free-to-play" and "FreeBSD" don't), and not "Open source intelligence".
    private static func leadingPriceOrLicenseWord(_ text: Substring) -> (word: String, after: Substring)? {
        for word in priceAndLicenseWords where text.prefix(word.count).lowercased() == word {
            let after = text.dropFirst(word.count)
            guard let next = after.first else { return (word, after) }
            guard next.isWhitespace || next == "," || next == "/" else { continue }
            if openSourceWords.contains(word),
               otherSensesOfOpenSource.contains(after.drop { $0.isWhitespace }.prefix { $0.isLetter }.lowercased()) {
                return nil
            }
            return (word, after)
        }
        return leadingLicenseAdjective(text)
    }

    /// A license adjective the text starts with: "GPL-licensed …", "BSD-style licensed …".
    private static func leadingLicenseAdjective(_ text: Substring) -> (word: String, after: Substring)? {
        // Fast path: the first letters of `licenseKinds`.
        guard let initial = text.first, "fFpPgGlLaAmMbB".contains(initial) else { return nil }
        let first = text.prefix { !$0.isWhitespace && $0 != "," }
        let lowercased = first.lowercased()
        if let suffix = ["-licensed", "-licenced"].first(where: { lowercased.hasSuffix($0) }),
           licenseKinds.contains(String(lowercased.dropLast(suffix.count))) {
            return ("licensed", text.dropFirst(first.count))
        }
        guard licenseKinds.contains(lowercased) else { return nil }
        let rest = text.dropFirst(first.count)
        guard rest.first == " " else { return nil }
        let second = rest.dropFirst().prefix { !$0.isWhitespace && $0 != "," }
        guard second == "licensed" || second == "licenced" else { return nil }
        return ("licensed", rest.dropFirst(1 + second.count))
    }

    /// Drops the spaces, commas, slashes, "&"s and "and"s that join the words ("Free, open-source, and encrypted …").
    private static func droppingConnectors(_ text: Substring) -> Substring {
        var rest = text
        while let first = rest.first {
            if first.isWhitespace || first == "," || first == "/" || first == "&" {
                rest = rest.dropFirst()
            } else if rest.prefix(3).lowercased() == "and", rest.dropFirst(3).first?.isWhitespace == true {
                rest = rest.dropFirst(3)
            } else {
                break
            }
        }
        return rest
    }

    // MARK: Helpers

    private static func lastPathComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// Reverse-DNS shape, not Apple's own, no globs.
    static func isPlausibleBundleID(_ candidate: String) -> Bool {
        guard candidate.count >= 3, candidate.count <= 155,
              !candidate.lowercased().hasPrefix("com.apple."),
              candidate.contains("."), !candidate.hasPrefix("."), !candidate.hasSuffix("."),
              !candidate.contains("..") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        guard candidate.unicodeScalars.allSatisfy({ allowed.contains($0) && $0.isASCII }) else { return false }
        // First label must be a letter-only TLD-like word ("com", "org", "md", "io", …).
        guard let first = candidate.split(separator: ".").first, (2...12).contains(first.count),
              first.allSatisfy(\.isLetter) else { return false }
        return true
    }
}

/// Derives likely bundle identifiers of a cask's app from its uninstall/zap stanzas.
enum BundleIDHeuristics {
    /// Zap folders whose next path component is usually the bundle id, with a weight.
    private static let zapPatterns: [(prefix: String, suffix: String?, weight: Int)] = [
        ("~/Library/Preferences/", ".plist", 3),
        ("~/Library/Containers/", nil, 2),
        ("~/Library/Saved Application State/", ".savedState", 2),
        ("~/Library/Caches/", nil, 1),
        ("~/Library/HTTPStorages/", nil, 1),
        ("~/Library/WebKit/", nil, 1),
        ("~/Library/Application Scripts/", nil, 1),
        ("~/Library/Cookies/", ".binarycookies", 1),
        ("~/Library/Application Support/", nil, 1),
    ]

    private static let helperWords = ["helper", "launcher", "updater", "crashreporter", "agent", "installer", "uninstaller", "daemon", "login"]

    static func rank(quit: [String], zapTrash: [String], appNames: [String], token: String) -> [String] {
        var scores: [String: Int] = [:]
        var order: [String] = []
        func add(_ id: String, _ weight: Int) {
            if scores[id] == nil { order.append(id) }
            scores[id, default: 0] += weight
        }

        for id in quit { add(id, 4) }
        for path in zapTrash {
            guard let match = zapPatterns.first(where: { path.hasPrefix($0.prefix) }) else { continue }
            var component = String(path.dropFirst(match.prefix.count).split(separator: "/").first ?? "")
            if let suffix = match.suffix {
                guard component.hasSuffix(suffix) else { continue }
                component.removeLast(suffix.count)
            } else if component.hasSuffix(".binarycookies") {
                component.removeLast(".binarycookies".count)
            }
            guard !component.contains("*"), HomebrewNormalizer.isPlausibleBundleID(component) else { continue }
            add(component, match.weight)
        }
        guard !scores.isEmpty else { return [] }

        let names = Set((appNames.map { ($0 as NSString).deletingPathExtension } + [token]).map(\.simplified))
        for id in order {
            let last = String(id.split(separator: ".").last ?? "").simplified
            if names.contains(last) { scores[id, default: 0] += 2 }
            if helperWords.contains(where: { last.contains($0) }) { scores[id, default: 0] -= 2 }
        }
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return order
            .filter { (scores[$0] ?? 0) > 0 }
            .sorted { lhs, rhs in
                let l = scores[lhs] ?? 0, r = scores[rhs] ?? 0
                return l != r ? l > r : (position[lhs] ?? 0) < (position[rhs] ?? 0)
            }
    }
}
