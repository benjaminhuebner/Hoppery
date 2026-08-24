//
//  CategoryMapper.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.08.26.
//

import BrewCore
import Foundation

/// Maps external category names to Hoppery's taxonomy and guesses categories from descriptions.
enum CategoryMapper {
    /// CaskFlow category key → Hoppery category.
    static func caskFlowCategory(_ key: String) -> AppCategory? {
        switch key {
        case "developerTools": .developerTools
        case "browsers": .browsers
        case "communication": .communication
        case "productivity", "officeTools": .productivity
        case "utilities", "screensaverWallpaper": .utilities
        case "designGraphics": .design
        case "audioMusic": .musicAudio
        case "videoMedia": .photoVideo
        case "games": .games
        case "securityPrivacy": .security
        case "financeCrypto": .finance
        case "cloudStorage": .networking
        case "scienceEducation": .education
        case "menuBar": .menuBar
        case "ai": .ai
        case "other": .other
        default: nil
        }
    }

    // MARK: Keyword heuristic

    private typealias Rule = KeywordMatcher.Rule

    private static let appRules: [Rule] = [
        Rule(category: .browsers, keywords: ["browser", "web browser"], weight: 3),
        Rule(category: .ai, keywords: ["ai ", "llm", "chatgpt", "gpt", "openai", "claude ", "gemini ", "copilot",
                                       "artificial intelligence", "machine learning", "ollama", "language model"], weight: 2),
        Rule(category: .developerTools, keywords: ["ide ", "code editor", "developer", "development", "programming", "git ",
                                                   "github", "sdk ", "api ", "debug", "docker", "container", "kubernetes",
                                                   "compiler", "terminal emulator", "terminal", "database", "sql",
                                                   "xcode", "simulator", "json", "regex", "http client", "devops",
                                                   "source code", "diff "]),
        Rule(category: .communication, keywords: ["chat", "messag", "email", "e mail", "mail client", "video call",
                                                  "video conferenc", "meeting", "messenger", "voip", "irc ", "slack",
                                                  "discord", "telegram", "whatsapp", "signal "]),
        Rule(category: .design, keywords: ["design", "drawing", "vector", "illustrat", "graphic", "3d ", "cad ",
                                           "modeling", "modelling", "sketch", "color picker", "colour", "font manager",
                                           "pixel art", "prototyp", "ui design", "icon "]),
        Rule(category: .photoVideo, keywords: ["photo", "video", "image", "camera", "movie", "film ", "screen record",
                                               "screen capture", "webcam", "raw ", "gif ", "streaming software", "obs "]),
        Rule(category: .musicAudio, keywords: ["music", "audio", "sound", "podcast", "midi", "daw ", "synth", "radio",
                                               "equalizer", "spotify", "playlist", "dj "]),
        Rule(category: .writing, keywords: ["markdown", "writing", "writer", "text editor", "note taking", "notes ",
                                            "note ", "journal", "notebook", "outliner", "word processor"]),
        Rule(category: .productivity, keywords: ["productivity", "todo", "to do", "task", "calendar", "project management",
                                                 "time track", "launcher", "clipboard", "window manag", "pdf", "office",
                                                 "spreadsheet", "presentation", "document", "mind map", "reminder",
                                                 "focus", "pomodoro", "automation", "shortcut", "snippet", "bookmark"]),
        Rule(category: .menuBar, keywords: ["menu bar", "menubar", "status bar"], weight: 2),
        Rule(category: .security, keywords: ["password", "vpn", "encrypt", "privacy", "security", "firewall", "antivirus",
                                             "malware", "authenticator", "2fa ", "two factor", "secure", "ad blocker",
                                             "tracker block"]),
        Rule(category: .games, keywords: ["game", "gaming", "emulator", "steam ", "minecraft", "chess", "puzzle",
                                          "multiplayer", "rpg "]),
        Rule(category: .education, keywords: ["learn", "education", "math", "science", "flashcard", "astronomy",
                                              "dictionary", "language learning", "student", "teaching", "scientific"]),
        Rule(category: .finance, keywords: ["finance", "financial", "crypto", "wallet", "bitcoin", "ethereum", "budget",
                                            "trading", "stock", "bank", "money", "invoice", "accounting", "expense"]),
        Rule(category: .business, keywords: ["crm ", "business", "enterprise", "erp ", "team collaboration", "workspace",
                                             "remote work", "sales "]),
        Rule(category: .networking, keywords: ["network", "ssh ", "ftp", "sftp", "vnc ", "remote desktop", "cloud storage",
                                               "file sync", "sync ", "dropbox", "proxy", "dns ", "wi fi", "wifi", "server",
                                               "torrent", "download manager", "s3 "]),
        Rule(category: .entertainment, keywords: ["stream", "tv ", "netflix", "anime", "comic", "manga", "e book", "ebook",
                                                  "reader", "media center", "youtube", "twitch"]),
        Rule(category: .utilities, keywords: ["utility", "utilities", "system monitor", "cleaner", "uninstall", "disk",
                                              "file manager", "backup", "archive", "unzip", "unarchiv", "keyboard", "mouse",
                                              "trackpad", "battery", "finder", "screenshot", "window", "display",
                                              "monitor", "converter", "tool "]),
    ]

    private static let toolRules: [Rule] = [
        Rule(category: .databases, keywords: ["database", "sql", "postgres", "mysql", "mariadb", "redis", "sqlite",
                                              "mongodb", "key value", "nosql", "query language", "orm "], weight: 3),
        Rule(category: .languages, keywords: ["programming language", "interpreter", "runtime", "language", "compiler",
                                              "python", "ruby", "javascript", "typescript", "nodejs", "node ", "java ", "rust ",
                                              "golang", "go ", "lua", "perl", "php", "haskell", "scala", "kotlin",
                                              "erlang", "elixir", "ocaml", "swift ", "dart ", "zig ", "jdk", "virtual machine",
                                              "dotnet", "net core", "statistical computing"],
             weight: 2),
        Rule(category: .shell, keywords: ["shell", "terminal", "prompt", "command line", "cli ", "zsh",
                                          "bash", "fish ", "tmux", "grep", "fuzzy", "directory", "directories", "files ",
                                          "file ", "ls ", "cd ", "history", "dotfiles", "pager", "find ", "tui ",
                                          "environment variables", "stream editor", "pipe ", "process viewer", "top "]),
        Rule(category: .networking, keywords: ["network", "http", "dns ", "ssh", "proxy", "vpn", "tcp", "udp", "ftp",
                                               "download", "curl", "web server", "packet", "ip ", "bandwidth", "tunnel",
                                               "load balancer", "url ", "quic", "socket", "netcat", "telnet", "rdp ",
                                               "remote desktop", "wireguard"], weight: 2),
        Rule(category: .media, keywords: ["video", "audio", "image", "media", "music", "mp3", "ffmpeg", "photo",
                                          "codec", "subtitle", "font", "pdf", "graphics", "png", "jpeg", "svg", "ocr ",
                                          "speech", "text shaping", "color management", "visualization"], weight: 2),
        Rule(category: .security, keywords: ["security", "password", "encrypt", "gpg", "pgp", "openpgp", "ssl", "tls ",
                                             "certificate", "vulnerab", "secret", "signing", "scanner", "penetration",
                                             "hash", "audit", "privacy", "anti virus", "antivirus", "malware",
                                             "reverse engineering", "2fa "], weight: 2),
        Rule(category: .developerTools, keywords: ["git ", "build", "debug", "lint", "format", "test", "api ", "json",
                                                   "yaml", "kubernetes", "docker", "container", "cloud", "aws ", "azure",
                                                   "terraform", "ci ", "library", "framework", "sdk", "developer",
                                                   "development", "code ", "source", "package manager", "version control",
                                                   "protocol buffers", "graphql", "deploy", "make ", "makefile", "cmake",
                                                   "linker", "llvm", "xcode", "dependency", "dependencies", "editor",
                                                   "vim ", "bazel", "codebase", "coding", "toolchain", "static site",
                                                   "generator", "uml ", "diagram", "parser", "registry", "github",
                                                   "llm ", "ai ", "inference", "theorem", "configuration", "compilation",
                                                   "diff ", "regex", "emulator", "virtualizer"]),
    ]

    /// Best-matching Mac app categories for a description (primary first, at most two).
    static func guessAppCategories(_ text: String) -> [AppCategory] {
        appMatcher.guess(text)
    }

    /// Best-matching command line tool categories (subset of `AppCategory.toolCategories`).
    static func guessToolCategories(_ text: String) -> [AppCategory] {
        let guessed = toolMatcher.guess(text)
        return guessed.isEmpty ? [.utilities] : guessed
    }

    private static let appMatcher = KeywordMatcher(appRules)
    private static let toolMatcher = KeywordMatcher(toolRules)
}

/// Keyword rules compiled into hash lookups over the words of a text, so guessing categories for ~13,000
/// packages stays in the tens of milliseconds.
///
/// Keyword syntax: words separated by spaces; every word but the last must match a whole word, the last
/// matches a word prefix unless the keyword ends with a space ("ai " matches "ai" but not "air").
struct KeywordMatcher: Sendable {
    /// Keywords that point to `category`; each one found adds `weight` to the category's score.
    struct Rule: Sendable {
        var category: AppCategory
        var keywords: [String]
        var weight: Int = 1
    }

    private struct Keyword: Sendable {
        var id: Int
        var rule: Int
        var weight: Int
        /// Words after the first (for phrases).
        var rest: [String]
        var lastIsExact: Bool
    }

    private let categories: [AppCategory]
    private let keywordCount: Int
    /// Single-word keywords matched as whole words, by word.
    private var exact: [String: [Keyword]] = [:]
    /// Single-word keywords matched as word prefixes, by prefix.
    private var prefixes: [String: [Keyword]] = [:]
    /// Multi-word keywords, by their (whole) first word.
    private var phrases: [String: [Keyword]] = [:]
    private var maxPrefixLength = 0

    init(_ rules: [Rule]) {
        categories = rules.map(\.category)
        var id = 0
        for (ruleIndex, rule) in rules.enumerated() {
            for raw in rule.keywords {
                let lastIsExact = raw.hasSuffix(" ")
                let words = raw.lowercased().split(separator: " ").map(String.init)
                guard let first = words.first else { continue }
                let keyword = Keyword(id: id, rule: ruleIndex, weight: rule.weight, rest: Array(words.dropFirst()),
                                      lastIsExact: lastIsExact)
                id += 1
                if words.count > 1 {
                    phrases[first, default: []].append(keyword)
                } else if lastIsExact {
                    exact[first, default: []].append(keyword)
                } else {
                    prefixes[first, default: []].append(keyword)
                    maxPrefixLength = max(maxPrefixLength, first.count)
                }
            }
        }
        keywordCount = id
    }

    func guess(_ text: String) -> [AppCategory] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        var matched = [Bool](repeating: false, count: keywordCount)
        var scores = [Int](repeating: 0, count: categories.count)
        func hit(_ keyword: Keyword) {
            guard !matched[keyword.id] else { return }
            matched[keyword.id] = true
            scores[keyword.rule] += keyword.weight
        }

        for (index, word) in words.enumerated() {
            exact[word]?.forEach(hit)
            if !prefixes.isEmpty {
                var prefix = ""
                for character in word.prefix(maxPrefixLength) {
                    prefix.append(character)
                    prefixes[prefix]?.forEach(hit)
                }
            }
            guard let candidates = phrases[word] else { continue }
            for keyword in candidates where index + keyword.rest.count < words.count {
                var ok = true
                for (offset, part) in keyword.rest.enumerated() {
                    let next = words[index + 1 + offset]
                    let isLast = offset == keyword.rest.count - 1
                    if isLast && !keyword.lastIsExact ? !next.hasPrefix(part) : next != part {
                        ok = false
                        break
                    }
                }
                if ok { hit(keyword) }
            }
        }

        guard let best = scores.max(), best > 0 else { return [] }
        let ranked = scores.enumerated().filter { $0.element > 0 }
            .sorted { $0.element != $1.element ? $0.element > $1.element : $0.offset < $1.offset }
        var result: [AppCategory] = []
        for (rule, score) in ranked where result.count < 2 && (result.isEmpty || score * 2 >= best) {
            if !result.contains(categories[rule]) { result.append(categories[rule]) }
        }
        return result
    }

    /// Lower-cased ASCII words; punctuation and hyphens separate words, non-ASCII bytes stay inside words.
    static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current: [UInt8] = []
        current.reserveCapacity(24)
        for byte in text.utf8 {
            switch byte {
            case 65...90: current.append(byte + 32)
            case 97...122, 48...57, 128...255: current.append(byte)
            default:
                if !current.isEmpty {
                    words.append(String(decoding: current, as: UTF8.self))
                    current.removeAll(keepingCapacity: true)
                }
            }
        }
        if !current.isEmpty { words.append(String(decoding: current, as: UTF8.self)) }
        return words
    }
}
