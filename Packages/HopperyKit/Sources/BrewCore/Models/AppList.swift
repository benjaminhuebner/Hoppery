//
//  AppList.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.11.26.
//

import Foundation

/// A list of apps to take to another Mac: kept in iCloud per Mac (`MacAppList`), or exported as a `.hoppery` file.
///
/// The file uses Homebrew's Brewfile syntax (`tap "user/repo"`, `brew "name"`, `cask "name"`), so
/// `brew bundle --file <file>` installs the same packages. Its document type conforms to plain text, so Quick Look
/// and text editors still show it.
///
/// Reading is lenient: a byte order mark, comments, both Ruby quote styles, `brew("x")`, options after the name and
/// unsupported lines (`mas`, `vscode`, …) are accepted, the unknown ones skipped. Names are validated like Homebrew
/// does, so nothing that could read as a command line option or a path gets through.
public struct AppList: Hashable, Sendable {
    /// A third-party tap the list's packages come from.
    public struct Tap: Hashable, Sendable {
        /// `user/repository`, lower-cased.
        public var name: String
        /// The git address it was cloned from, when it isn't GitHub's default for the name.
        public var remote: String?
        /// The tap was trusted on the source Mac. Written for `brew bundle`; Hoppery asks again before adding a tap.
        public var isTrusted: Bool

        public init(name: String, remote: String? = nil, isTrusted: Bool = false) {
            self.name = name; self.remote = remote; self.isTrusted = isTrusted
        }
    }

    public enum Entry: Hashable, Sendable {
        /// A cask token, or a tap cask's full name (`user/repository/token`).
        case cask(String)
        /// A formula name, or a tap formula's full name.
        case formula(String)

        /// Identifies the entry within a list, whatever it resolves to.
        public var key: String {
            switch self {
            case .cask(let token): "cask:\(token)"
            case .formula(let name): "formula:\(name)"
            }
        }
    }

    public var taps: [Tap]
    public var entries: [Entry]

    public init(taps: [Tap] = [], entries: [Entry] = []) {
        self.taps = taps; self.entries = entries
    }

    public static let fileExtension = "hoppery"
    /// The document type declared in the app's Info.plist.
    public static let typeIdentifier = "com.benjaminhuebner.hoppery.app-list"
    /// The largest file read as a list; a real one is a few kilobytes.
    public static let maximumFileSize = 1_000_000
}

// MARK: - Writing

extension AppList {
    /// The file's text: `header` as comment lines, then taps, formulae and casks as Homebrew writes them (each group
    /// sorted, taps first so `brew bundle` has them before their packages).
    public func text(header: [String]) -> String {
        var lines = header.map { "# \(Self.oneLine($0))" }
        if !lines.isEmpty { lines.append("") }

        for tap in taps.sorted(by: { $0.name < $1.name }) {
            var line = "tap \(Self.quoted(tap.name))"
            if let remote = tap.remote { line += ", \(Self.quoted(remote))" }
            if tap.isTrusted { line += ", trusted: true" }
            lines.append(line)
        }
        var formulae: [String] = [], casks: [String] = []
        for entry in entries {
            switch entry {
            case .cask(let token): casks.append(token)
            case .formula(let name): formulae.append(name)
            }
        }
        lines += formulae.sorted().map { "brew \(Self.quoted($0))" }
        lines += casks.sorted().map { "cask \(Self.quoted($0))" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A Ruby string literal. `#` is escaped too: in double quotes `#{…}` would run as code under `brew bundle`.
    private static func quoted(_ value: String) -> String {
        var out = "\""
        for character in oneLine(value) {
            if character == "\\" || character == "\"" || character == "#" { out.append("\\") }
            out.append(character)
        }
        return out + "\""
    }

    private static func oneLine(_ value: String) -> String {
        value.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}

// MARK: - Reading

extension AppList {
    /// Reads a list leniently (see the type's description). Entries keep the file's order; repeats are dropped.
    public init(parsing text: String) {
        var taps: [Tap] = []
        var entries: [Entry] = []
        var seen: Set<String> = []

        var body = Substring(text)
        if body.first == "\u{FEFF}" { body = body.dropFirst() }
        for rawLine in body.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            guard let call = Call(line) else { continue }
            switch call.method {
            case "tap":
                guard let name = Self.tapName(call.strings[0]), taps.allSatisfy({ $0.name != name }) else { continue }
                // Only an address `git` can clone: never one that could read as an option.
                let remote = call.strings.count > 1 && TapReference.parse(call.strings[1]) != nil ? call.strings[1] : nil
                let trusted = call.rest.range(of: #"\btrusted:\s*true\b"#, options: .regularExpression) != nil
                taps.append(Tap(name: name, remote: remote, isTrusted: trusted))
            case "brew":
                guard let name = Self.packageName(call.strings[0]), seen.insert(Entry.formula(name).key).inserted else { continue }
                entries.append(.formula(name))
            case "cask":
                guard let token = Self.packageName(call.strings[0]), seen.insert(Entry.cask(token).key).inserted else { continue }
                entries.append(.cask(token))
            default:
                continue
            }
        }
        self.init(taps: taps, entries: entries)
    }

    /// A formula name or cask token, lower-cased, without Homebrew's own tap prefix (`homebrew/cask/firefox` is
    /// `firefox`) and with a tap's "homebrew-" prefix dropped (`user/homebrew-tools/x` is `user/tools/x`). Nil for
    /// anything else, in particular a path or an option.
    static func packageName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespaces).lowercased()
        for prefix in ["homebrew/core/", "homebrew/cask/", "homebrew/homebrew/"] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            return isPackageComponent(name) ? name : nil
        case 3:
            var repository = parts[1]
            if repository.hasPrefix("homebrew-") { repository = repository.dropFirst("homebrew-".count) }
            let full = "\(parts[0])/\(repository)/\(parts[2])"
            guard let tap = TapName.ofPackage(full), isPackageComponent(String(parts[2])) else { return nil }
            // Homebrew's other taps (cask-fonts, cask-versions) were merged into homebrew/cask and homebrew/core.
            return TapName.isOfficial(tap) ? String(parts[2]) : full
        default:
            return nil
        }
    }

    /// `user/repository` of a third-party tap, as Homebrew names it (`Dsl.sanitize_tap_name`); nil for Homebrew's own.
    private static func tapName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "/homebrew-", with: "/")
        guard TapName.isValid(name), !TapName.isOfficial(name) else { return nil }
        return name
    }

    /// Characters of a formula name or cask token (`HOMEBREW_PACKAGE_NAME_REGEX`, lower-cased).
    private static let packageCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_.+@-")

    private static func isPackageComponent(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 128 && !name.hasPrefix("-") && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy(packageCharacters.contains)
    }

    /// One Brewfile line as a method call: `name "a", "b", key: …` or `name("a", …)`. Only the leading string
    /// arguments are read; options after them are kept as text.
    private struct Call {
        let method: String
        /// At least one.
        let strings: [String]
        let rest: Substring

        init?(_ line: String) {
            var reader = LineReader(Substring(line))
            let method = reader.word()
            guard !method.isEmpty else { return nil }
            let spaces = reader.skipSpaces()
            let parenthesis = reader.take("(")
            guard spaces > 0 || parenthesis else { return nil }
            reader.skipSpaces()
            var strings: [String] = []
            while let string = reader.stringLiteral() {
                strings.append(string)
                reader.skipSpaces()
                guard reader.take(",") else { break }
                reader.skipSpaces()
            }
            guard !strings.isEmpty else { return nil }
            self.method = method
            self.strings = strings
            self.rest = reader.remainder
        }
    }

    /// Reads a line from left to right.
    private struct LineReader {
        private(set) var remainder: Substring

        init(_ text: Substring) { remainder = text }

        @discardableResult
        mutating func skipSpaces() -> Int {
            let count = remainder.prefix { $0 == " " || $0 == "\t" }.count
            remainder = remainder.dropFirst(count)
            return count
        }

        mutating func take(_ literal: String) -> Bool {
            guard remainder.hasPrefix(literal) else { return false }
            remainder = remainder.dropFirst(literal.count)
            return true
        }

        /// Letters and "_" (a method or option name).
        mutating func word() -> String {
            let word = remainder.prefix { ($0.isASCII && $0.isLetter) || $0 == "_" }
            remainder = remainder.dropFirst(word.count)
            return String(word)
        }

        /// A string in double or single quotes; a backslash keeps the next character as it is.
        mutating func stringLiteral() -> String? {
            guard let quote = remainder.first, quote == "\"" || quote == "'" else { return nil }
            var value = ""
            var escaped = false
            var index = remainder.index(after: remainder.startIndex)
            while index < remainder.endIndex {
                let character = remainder[index]
                if escaped {
                    value.append(character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == quote {
                    remainder = remainder[remainder.index(after: index)...]
                    return value
                } else {
                    value.append(character)
                }
                index = remainder.index(after: index)
            }
            return nil
        }
    }
}
