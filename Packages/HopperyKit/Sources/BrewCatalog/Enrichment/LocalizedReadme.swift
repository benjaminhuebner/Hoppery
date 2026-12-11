//
//  LocalizedReadme.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.12.26.
//

import BrewCore
import Foundation
import NaturalLanguage

/// A repository's README in the language Hoppery shows. There is no standard: translations are named `README.de.md`,
/// `README_DE.md`, `README-de-DE.md`, `LIESMICH.md`, `LISEZMOI.md`, kept in a documentation folder, `i18n/`,
/// `translations/` or `i18n/de/README.md`, and usually linked from a line at the top of the main README. Both are
/// read: the links find files at unusual paths, the file names find translations nobody linked.
enum LocalizedReadme {
    struct Candidate: Hashable, Sendable {
        /// Path in the repository, without a leading slash.
        var path: String
        /// BCP 47 tag as the repository writes it, normalized ("de", "de-DE", "zh-Hans").
        var language: String
        var isLinked: Bool
        var size: Int?
    }

    /// A translation smaller than this share of the main README is a stub or a partial translation.
    static let minSizeRatio = 0.5
    static let minBytes = 500

    // MARK: Language tags

    /// Country codes, ISO 639-2 codes and names that READMEs use instead of language codes. They win over a two-letter
    /// language code with the same letters (`kr` is Kanuri, `tw` Twi, `br` Breton, but in READMEs they mean Korean,
    /// Traditional Chinese and Brazilian Portuguese).
    private static let aliases: [String: String] = [
        "jp": "ja", "kr": "ko", "cn": "zh-Hans", "zhcn": "zh-Hans", "chs": "zh-Hans", "sc": "zh-Hans",
        "tw": "zh-Hant", "zhtw": "zh-Hant", "cht": "zh-Hant", "tc": "zh-Hant", "hk": "zh-Hant-HK", "gr": "el",
        "dk": "da", "ua": "uk", "cz": "cs", "vn": "vi", "ir": "fa", "ge": "ka", "br": "pt-BR", "ptbr": "pt-BR",
        "ptpt": "pt-PT", "enus": "en-US", "engb": "en-GB", "se": "sv", "rs": "sr", "il": "he", "kz": "kk",
        "ger": "de", "deu": "de", "german": "de", "deutsch": "de", "eng": "en", "english": "en", "fre": "fr",
        "fra": "fr", "french": "fr", "spa": "es", "spanish": "es", "ita": "it", "italian": "it", "jpn": "ja",
        "japanese": "ja", "kor": "ko", "korean": "ko", "chi": "zh-Hans", "zho": "zh-Hans", "chinese": "zh-Hans",
        "rus": "ru", "russian": "ru", "por": "pt", "portuguese": "pt", "dut": "nl", "nld": "nl", "dutch": "nl",
        "pol": "pl", "polish": "pl", "tur": "tr", "turkish": "tr", "ukr": "uk", "ukrainian": "uk",
    ]
    private static let languageCodes: Set<String> = Set(
        Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }
    )

    /// The language a file name's or folder's tag names, or nil when it isn't one ("dev", "docker", "old").
    static func languageTag(_ raw: String) -> String? {
        let tag = raw.lowercased().replacingOccurrences(of: "_", with: "-")
        if let alias = aliases[tag] ?? aliases[tag.replacingOccurrences(of: "-", with: "")] { return alias }
        var parts = tag.split(separator: "-").map(String.init)
        guard !parts.isEmpty else { return nil }
        let first = parts.removeFirst()
        guard languageCodes.contains(first) else { return nil }
        var result = [first]
        for part in parts {
            if part.count == 4, part.allSatisfy(\.isLetter) {
                result.append(part.prefix(1).uppercased() + part.dropFirst())
            } else if (part.count == 2 && part.allSatisfy(\.isLetter)) || (part.count == 3 && part.allSatisfy(\.isNumber)) {
                result.append(part.uppercased())
            } else {
                return nil
            }
        }
        return result.joined(separator: "-")
    }

    // MARK: Candidates in the file tree

    nonisolated(unsafe) private static let readmeNames = /^(?i:readme|liesmich|lisezmoi)(?:[._-](.+?))?\.(?i:md|markdown|mdown|mkd)$/
    /// Folders that hold translations of the README (also below the documentation folder or `.github/`).
    private static let translationFolders: Set<String> = [
        "i18n", "l10n", "translations", "translation", "locales", "locale", "lang", "langs", "languages", "readme",
        "readmes", "readme-i18n", "readme_i18n",
    ]
    private static let documentationFolders: Set<String> = [".github", "docs", "doc"]

    /// The language of a README file name: `README.de.md` → "de", `LIESMICH.md` → "de", `LISEZMOI.md` → "fr",
    /// `README.md` → nil.
    static func language(ofFileName name: String) -> String? {
        guard let match = name.wholeMatch(of: readmeNames) else { return nil }
        if let tag = match.output.1 { return languageTag(String(tag)) }
        let lower = name.lowercased()
        return lower.hasPrefix("liesmich") ? "de" : lower.hasPrefix("lisezmoi") ? "fr" : nil
    }

    /// Translations of the main README among the repository's files.
    static func candidates(in entries: [(path: String, size: Int?)], mainPath: String) -> [Candidate] {
        let mainFolder = folder(of: mainPath)
        var found: [Candidate] = []
        for entry in entries {
            var parts = entry.path.split(separator: "/").map(String.init)
            guard let name = parts.popLast() else { continue }
            if let language = language(ofFileName: name) {
                guard isTranslationFolder(parts) || parts == mainFolder else { continue }
                found.append(Candidate(path: entry.path, language: language, isLinked: false, size: entry.size))
            } else if let match = name.wholeMatch(of: readmeNames), match.output.1 == nil,
                      name.lowercased().hasPrefix("readme"),
                      let tagFolder = parts.popLast(), let language = languageTag(tagFolder),
                      let parent = parts.last, translationFolders.contains(parent.lowercased()),
                      isTranslationFolder(parts) {
                // i18n/de/README.md
                found.append(Candidate(path: entry.path, language: language, isLinked: false, size: entry.size))
            }
        }
        return found
    }

    private static func isTranslationFolder(_ parts: [String]) -> Bool {
        let lower = parts.map { $0.lowercased() }
        switch lower.count {
        case 0: return true
        case 1: return documentationFolders.contains(lower[0]) || translationFolders.contains(lower[0])
        case 2: return documentationFolders.contains(lower[0]) && translationFolders.contains(lower[1])
        default: return false
        }
    }

    private static func folder(of path: String) -> [String] {
        Array(path.split(separator: "/").map(String.init).dropLast())
    }

    // MARK: Candidates linked from the main README

    /// Language switcher links of the main README (`[German](README.de.md)`, `<a href="i18n/README-DE.md">🇩🇪</a>`,
    /// reference-style links, absolute links into the same repository). A link counts from any folder; the file
    /// name's tag names the language, else the link's text.
    static func linkedCandidates(in markdown: String, mainPath: String, owner: String, name: String) -> [Candidate] {
        var links: [(label: String, target: String)] = []
        let definitions = Dictionary(
            markdown.matches(of: /(?m)^[ \t]{0,3}\[([^\]\n]+)\]:[ \t]*<?([^\s>]+)>?/).map {
                (String($0.output.1).lowercased(), String($0.output.2))
            },
            uniquingKeysWith: { first, _ in first }
        )
        for match in markdown.matches(of: /\[((?:[^\[\]\n]|\[[^\[\]\n]*\])*)\]\(\s*<?([^\s()<>]+)>?(?:\s+"[^"\n]*")?\s*\)/) {
            links.append((String(match.output.1), String(match.output.2)))
        }
        for match in markdown.matches(of: /\[((?:[^\[\]\n]|\[[^\[\]\n]*\])*)\]\[([^\]\n]*)\]/) {
            let reference = match.output.2.isEmpty ? match.output.1 : match.output.2
            if let target = definitions[String(reference).lowercased()] { links.append((String(match.output.1), target)) }
        }
        for match in markdown.matches(of: /(?is)<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)<\/a>/) {
            links.append((String(match.output.2), String(match.output.1)))
        }

        var found: [Candidate] = []
        for link in links {
            guard let path = repositoryPath(of: link.target, mainPath: mainPath, owner: owner, name: name),
                  path.caseInsensitiveCompare(mainPath) != .orderedSame,
                  let fileName = path.split(separator: "/").last,
                  fileName.wholeMatch(of: readmeNames) != nil else { continue }
            var language = Self.language(ofFileName: String(fileName))
            if language == nil {
                let parts = folder(of: path)
                language = parts.last.flatMap(languageTag) ?? Self.language(ofLabel: link.label)
            }
            guard let language else { continue }
            found.append(Candidate(path: path, language: language, isLinked: true, size: nil))
        }
        return found
    }

    /// The repository path a link of the README at `mainPath` points to, or nil for links elsewhere.
    static func repositoryPath(of target: String, mainPath: String, owner: String, name: String) -> String? {
        var target = target
        if let cut = target.firstIndex(where: { $0 == "#" || $0 == "?" }) { target = String(target[..<cut]) }
        guard !target.isEmpty else { return nil }
        var parts: [String]
        if target.lowercased().hasPrefix("http://") || target.lowercased().hasPrefix("https://") {
            guard let url = URL(string: target), let host = url.host()?.lowercased(),
                  host == "github.com" || host == "www.github.com" else { return nil }
            let components = url.path(percentEncoded: false).split(separator: "/").map(String.init)
            guard components.count >= 5, components[0].lowercased() == owner.lowercased(),
                  components[1].lowercased() == name.lowercased(), components[2] == "blob" else { return nil }
            parts = Array(components.dropFirst(4))
        } else if target.contains(":") {
            return nil
        } else {
            let decoded = target.removingPercentEncoding ?? target
            parts = decoded.hasPrefix("/") ? [] : folder(of: mainPath)
            parts += decoded.split(separator: "/").map(String.init)
        }
        var normalized: [String] = []
        for part in parts {
            switch part {
            case ".", "": continue
            case "..": guard normalized.popLast() != nil else { return nil }
            default: normalized.append(part)
            }
        }
        return normalized.isEmpty ? nil : normalized.joined(separator: "/")
    }

    /// The language a switcher link's text names: "Deutsch", "German", "DE", "🇩🇪", ":de:", a badge's alt text or
    /// a shields.io `lang-de` badge.
    static func language(ofLabel label: String) -> String? {
        var texts = label.matches(of: /(?i)alt\s*=\s*["']([^"']*)["']/).map { String($0.output.1) }
        texts += label.matches(of: /!\[([^\]]*)\]/).map { String($0.output.1) }
        if let badge = label.firstMatch(of: /(?i)(?:lang|language)-([a-z]{2}(?:[-_][a-z]{2,4})?)\b/) {
            texts.append(String(badge.output.1))
        }
        let visible = label
            .replacing(/!\[[^\]]*\]\([^)]*\)/, with: " ")
            .replacing(/<[^>]+>/, with: " ")
        texts.append(visible)
        for text in texts {
            if let language = languageOfFlag(in: text) { return language }
            let words = text.lowercased()
                .replacing(/:([a-z]{2}):/, with: { " \($0.output.1) " })
                .split(whereSeparator: { !$0.isLetter && $0 != "-" && $0 != "_" })
                .map(String.init)
            for word in words {
                if let language = languageNames[word] { return language }
            }
            // A bare code as the whole label: "DE", "de-DE".
            if words.count == 1, let word = words.first, word.count <= 5, let tag = languageTag(word) { return tag }
        }
        return nil
    }

    private static let languageNames: [String: String] = [
        "deutsch": "de", "german": "de", "english": "en", "englisch": "en", "français": "fr", "francais": "fr",
        "french": "fr", "español": "es", "espanol": "es", "spanish": "es", "italiano": "it", "italian": "it",
        "português": "pt", "portugues": "pt", "portuguese": "pt", "nederlands": "nl", "dutch": "nl", "polski": "pl",
        "polish": "pl", "türkçe": "tr", "turkish": "tr", "русский": "ru", "russian": "ru", "українська": "uk",
        "ukrainian": "uk", "日本語": "ja", "japanese": "ja", "한국어": "ko", "korean": "ko", "简体中文": "zh-Hans",
        "简中": "zh-Hans", "中文": "zh-Hans", "chinese": "zh-Hans", "繁體中文": "zh-Hant", "繁体中文": "zh-Hant",
        "正體中文": "zh-Hant", "svenska": "sv", "dansk": "da", "norsk": "nb", "suomi": "fi", "čeština": "cs",
        "magyar": "hu", "română": "ro", "ελληνικά": "el", "العربية": "ar", "فارسی": "fa", "עברית": "he",
        "tiếng": "vi", "bahasa": "id", "हिन्दी": "hi", "ไทย": "th",
    ]

    /// Flags are countries, not languages: only the ones that stand for one language.
    private static let flagLanguages: [String: String] = [
        "DE": "de", "AT": "de", "GB": "en", "US": "en", "FR": "fr", "ES": "es", "IT": "it", "PT": "pt-PT",
        "BR": "pt-BR", "NL": "nl", "PL": "pl", "TR": "tr", "RU": "ru", "UA": "uk", "JP": "ja", "KR": "ko",
        "CN": "zh-Hans", "TW": "zh-Hant", "HK": "zh-Hant-HK", "SE": "sv", "DK": "da", "NO": "nb", "FI": "fi",
        "CZ": "cs", "HU": "hu", "RO": "ro", "GR": "el", "IL": "he", "IR": "fa", "VN": "vi", "ID": "id", "TH": "th",
    ]

    private static func languageOfFlag(in text: String) -> String? {
        let base: UInt32 = 0x1F1E6
        let scalars = Array(text.unicodeScalars)
        for index in scalars.indices.dropLast() {
            let first = scalars[index].value, second = scalars[index + 1].value
            guard (base...base + 25).contains(first), (base...base + 25).contains(second),
                  let a = Unicode.Scalar(first - base + 65), let b = Unicode.Scalar(second - base + 65) else { continue }
            if let language = flagLanguages[String([Character(a), Character(b)])] { return language }
        }
        return nil
    }

    // MARK: Choosing

    /// The best translation for `target` (the language Hoppery shows, with the user's region), or nil. With the
    /// repository's file sizes (`sizes`, nil when the file list couldn't be read), a linked file must exist and every
    /// file must be large enough to be a whole translation of the main README.
    static func choose(_ candidates: [Candidate], target: Locale.Language, region: Locale.Region?,
                       mainSize: Int?, sizes: [String: Int]?) -> Candidate? {
        let targetCode = target.languageCode?.identifier
        let targetScript = Locale.Language(identifier: target.maximalIdentifier).script
        var byPath: [String: Candidate] = [:]
        for var candidate in candidates {
            if let sizes {
                guard let size = sizes[candidate.path] else { continue }
                candidate.size = size
            }
            let language = Locale.Language(identifier: candidate.language)
            guard language.languageCode?.identifier == targetCode,
                  Locale.Language(identifier: language.maximalIdentifier).script == targetScript else { continue }
            if let size = candidate.size {
                guard size >= minBytes else { continue }
                if let mainSize, Double(size) < Double(mainSize) * minSizeRatio { continue }
            }
            // The same file found by name and by a link: keep it once, linked.
            var merged = byPath[candidate.path] ?? candidate
            merged.isLinked = merged.isLinked || candidate.isLinked
            merged.size = merged.size ?? candidate.size
            byPath[candidate.path] = merged
        }
        return byPath.values.min { rank($0, region: region).lexicographicallyPrecedes(rank($1, region: region)) }
    }

    private static func rank(_ candidate: Candidate, region: Locale.Region?) -> [Int] {
        let candidateRegion = Locale.Language(identifier: candidate.language).region
        let regionScore = candidateRegion == nil ? 1 : (candidateRegion == region ? 0 : 2)
        let depth = candidate.path.split(separator: "/").count
        let isMarkdown = candidate.path.lowercased().hasSuffix(".md") ? 0 : 1
        return [candidate.isLinked ? 0 : 1, regionScore, depth, isMarkdown, candidate.path.count]
    }

    // MARK: Checking the text

    /// The language of a README's prose, when NaturalLanguage is confident about it. Code, HTML, link targets and
    /// URLs are left out first: they read as no language or as the wrong one.
    static func detectedLanguage(of text: String) -> String? {
        let prose = text
            .replacing(/(?s)```.*?```/, with: " ")
            .replacing(/(?s)<!--.*?-->/, with: " ")
            .replacing(/`[^`\n]*`/, with: " ")
            .replacing(/!\[[^\]]*\]\([^)]*\)/, with: " ")
            .replacing(/\]\([^)]*\)/, with: "]")
            .replacing(/<[^>]+>/, with: " ")
            .replacing(/https?:\/\/\S+/, with: " ")
        // Sentences, not labels: a list of language names at the top reads as any of them.
        let sentences = prose.components(separatedBy: "\n").filter { $0.count >= 40 }.joined(separator: "\n")
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String((sentences.count >= 200 ? sentences : prose).prefix(6000)))
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= 0.6 else { return nil }
        return language.rawValue
    }

    static func isLanguage(_ text: String, _ target: Locale.Language) -> Bool {
        guard let detected = detectedLanguage(of: text) else { return false }
        return Locale.Language(identifier: detected).languageCode == target.languageCode
    }

    /// A README without what it says about its languages: a translator's disclaimer at the top (that the text was
    /// machine translated or may be out of date, Co-op Translator's block) and the links to the other languages.
    static func strippingTranslationNotes(_ markdown: String) -> String {
        // "\r\n" is one character, which the split into lines below doesn't see.
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacing(
            /(?s)<!--\s*CO-OP TRANSLATOR DISCLAIMER START\s*-->.*?<!--\s*CO-OP TRANSLATOR DISCLAIMER END\s*-->/,
            with: ""
        )
        text = text.replacing(/(?s)<!--\s*CO-OP TRANSLATOR (?:METADATA|LANGUAGES TABLE) START\s*-->.*?END\s*-->/, with: "")
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let note = /(?i)übersetz|maschinell|maßgeblich|automati|translat|tradu|machine|outdated|out of date|obsolète|original/
        var index = 0
        var contentSeen = 0
        while index < lines.count, contentSeen < 40 {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { index += 1; continue }
            contentSeen += 1
            if isLanguageSwitcher(line) {
                lines.remove(at: index)
                continue
            }
            // A quote block or one emphasized line about the translation.
            let isQuote = line.hasPrefix(">")
            let isEmphasis = (line.hasPrefix("*") || line.hasPrefix("_")) && !line.hasPrefix("* ") && !line.hasPrefix("- ")
            if isQuote || isEmphasis {
                var end = index
                if isQuote {
                    while end + 1 < lines.count, lines[end + 1].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                        end += 1
                    }
                }
                let block = lines[index...end].joined(separator: " ")
                if block.count < 600, block.contains(note) {
                    lines.removeSubrange(index...end)
                    continue
                }
                index = end + 1
                continue
            }
            index += 1
        }
        return lines.joined(separator: "\n")
    }

    /// "English | German | Chinese", "[🇬🇧 English](README.md) · [🇩🇪 German](README.de.md)", or one language per
    /// line ("**🇬🇧 English**\", "[🇩🇪 German](i18n/de/Readme.md)\", "[🌎 Help translate!](…)").
    private static func isLanguageSwitcher(_ raw: String) -> Bool {
        // Flag emoji's tag characters cling to the character before them ("<summary>󠁧󠁿🇬🇧"), so patterns miss it.
        let line = String(String.UnicodeScalarView(raw.unicodeScalars.filter { !(0xE0000...0xE007F).contains($0.value) }))
        let readmeLinks = line.matches(of: /(?i)(?:\]\(|href\s*=\s*["'])[^)"']*(?:readme|liesmich|lisezmoi)[^)"'\/]*\.(?:md|markdown)/).count
        if readmeLinks >= 2 { return true }
        let visible = line
            .replacing(/\]\([^)]*\)/, with: "]")
            .replacing(/<[^>]+>/, with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \\*_[]|•·").union(.whitespaces))
        if readmeLinks == 1 || visible.count <= 30, language(ofLabel: visible) != nil, visible.count <= 40 { return true }
        if line.contains("](") || line.contains("href"), visible.count <= 40,
           visible.contains(/(?i)translat|übersetz|tradu/) { return true }
        let pieces = line.split(whereSeparator: { "|•·/".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return pieces.count >= 2 && pieces.allSatisfy { piece in
            piece.count <= 25 && language(ofLabel: piece) != nil
        }
    }
}

// MARK: - Fetching

extension LocalizedReadme {
    enum Outcome: Sendable, Equatable {
        case found(text: String, base: URL)
        /// No usable translation: show the main README.
        case none
        /// A translation may exist but couldn't be read (offline, rate limit): try again later.
        case unavailable
    }

    /// The README in `target`'s language when the main README is in another one and the repository has a whole
    /// translation. Switcher links are tried first (no API request); the file list (one API request) only when no
    /// link leads to one.
    static func find(for repository: GitHubRepository, main: (text: String, base: URL), target: Locale.Language,
                     region: Locale.Region?, github: GitHubClient, session: URLSession) async -> Outcome {
        let mainLanguage = detectedLanguage(of: main.text).map(Locale.Language.init(identifier:))
            ?? Locale.Language(identifier: "en")
        guard mainLanguage.languageCode != target.languageCode else { return .none }
        let mainPath = repositoryPath(ofRaw: main.base, in: repository) ?? "README.md"
        let mainSize = main.text.utf8.count
        let linked = linkedCandidates(in: main.text, mainPath: mainPath, owner: repository.owner, name: repository.name)

        var tried = Set<String>()
        if let pick = choose(linked, target: target, region: region, mainSize: nil, sizes: nil) {
            tried.insert(pick.path)
            let outcome = await fetch(pick, of: repository, mainSize: mainSize, target: target, session: session)
            if outcome != .none { return outcome }
        }
        switch await github.tree(for: repository) {
        case .found(let entries):
            let blobs = entries.filter { $0.type == "blob" }
            let sizes = Dictionary(blobs.compactMap { entry in entry.size.map { (entry.path, $0) } },
                                   uniquingKeysWith: { first, _ in first })
            let named = candidates(in: blobs.map { ($0.path, $0.size) }, mainPath: mainPath)
            let remaining = (linked + named).filter { !tried.contains($0.path) }
            guard let pick = choose(remaining, target: target, region: region, mainSize: sizes[mainPath] ?? mainSize,
                                    sizes: sizes) else { return .none }
            return await fetch(pick, of: repository, mainSize: mainSize, target: target, session: session)
        case .missing:
            return .none
        case .unavailable:
            return .unavailable
        }
    }

    private static func fetch(_ candidate: Candidate, of repository: GitHubRepository, mainSize: Int,
                              target: Locale.Language, session: URLSession) async -> Outcome {
        guard let url = repository.rawFileURL(candidate.path) else { return .none }
        let request = CatalogHTTPClient.request(url, timeout: 15, accept: "text/markdown, text/plain, */*")
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: ReadmeScreenshotFinder.maxReadmeBytes, deadline: 30, truncate: true,
                session: session)
        } catch {
            return CatalogFetchError.isTransient(error) ? .unavailable : .none
        }
        // A stub or a partial translation says less than the main README.
        guard data.count >= minBytes, Double(data.count) >= Double(mainSize) * minSizeRatio else { return .none }
        let text = strippingTranslationNotes(String(decoding: data, as: UTF8.self))
        guard isLanguage(text, target) else { return .none }
        return .found(text: text, base: response.url ?? url)
    }

    /// `i18n/README.md` for `https://raw.githubusercontent.com/owner/repo/<ref>/i18n/README.md`.
    static func repositoryPath(ofRaw url: URL, in repository: GitHubRepository) -> String? {
        guard url.host()?.lowercased() == "raw.githubusercontent.com" else { return nil }
        let parts = url.path(percentEncoded: false).split(separator: "/").map(String.init)
        guard parts.count >= 4, parts[0].lowercased() == repository.owner.lowercased(),
              parts[1].lowercased() == repository.name.lowercased() else { return nil }
        return parts.dropFirst(3).joined(separator: "/")
    }
}
