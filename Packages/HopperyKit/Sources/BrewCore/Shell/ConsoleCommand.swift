//
//  ConsoleCommand.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.11.26.
//

import Foundation

/// A command typed into the console in expert mode: one `brew` or `zb` command with its arguments, split the way a
/// shell splits words ('single' and "double" quotes, backslash escapes). It runs as argv, never through a shell, so
/// pipes, redirects, variables, command lists and `sudo` are refused instead of passed on.
public struct ConsoleCommand: Sendable, Hashable {
    /// The package manager whose program runs (`brew` → Homebrew, `zb` → zerobrew).
    public let manager: SourceKind
    /// The arguments after the program's name.
    public let arguments: [String]

    public init(manager: SourceKind, arguments: [String]) {
        self.manager = manager
        self.arguments = arguments
    }

    public enum ParseError: Error, Equatable, Sendable {
        case empty
        case unknownProgram(String)
        case sudo
        case shellSyntax(Character)
        case unbalancedQuote
        case needsTerminal(String)

        /// What the console says instead of running the line.
        public var message: String {
            switch self {
            case .empty:
                String(localized: "Type a brew or zb command.", bundle: #bundle)
            case .unknownProgram(let name):
                String(localized: "The console runs brew and zb commands, not “\(name)”.", bundle: #bundle,
                       comment: "%@ is the program the person typed.")
            case .sudo:
                String(
                    localized: "The console doesn’t run sudo. Commands that need administrator rights ask for your password themselves.",
                    bundle: #bundle)
            case .shellSyntax(let character):
                String(
                    localized: "The console runs one command at a time, without pipes, redirects or variables (“\(String(character))”). Put the character in quotes to pass it on.",
                    bundle: #bundle, comment: "%@ is a character such as | or >.")
            case .unbalancedQuote:
                String(localized: "A quote isn’t closed.", bundle: #bundle)
            case .needsTerminal(let command):
                String(localized: "“\(command)” needs a terminal. Run it in Terminal instead.", bundle: #bundle,
                       comment: "%@ is a command such as brew edit.")
            }
        }
    }

    /// Subcommands that wait for typing or open an editor: there is no terminal behind the console.
    private static let interactive: [SourceKind: Set<String>] = [
        .homebrew: ["sh", "irb", "edit", "ruby", "debugger", "create", "bundle exec", "bundle sh", "bundle edit",
                    "cask edit"],
        .zerobrew: [],
    ]

    /// Characters a shell would treat as syntax when they aren't quoted.
    private static let shellCharacters: Set<Character> = ["|", ";", "&", "<", ">", "$", "`", "(", ")"]

    /// Parses a typed line ("brew info --cask firefox").
    public static func parse(_ line: String) -> Result<ConsoleCommand, ParseError> {
        let words: [String]
        switch split(line) {
        case .success(let value): words = value
        case .failure(let error): return .failure(error)
        }
        guard let program = words.first else { return .failure(.empty) }
        let manager: SourceKind
        switch (program as NSString).lastPathComponent {
        case "brew": manager = .homebrew
        case "zb", "zerobrew": manager = .zerobrew
        case "sudo": return .failure(.sudo)
        default: return .failure(.unknownProgram(program))
        }
        let arguments = Array(words.dropFirst())
        let subcommand = arguments.first { !$0.hasPrefix("-") } ?? ""
        let pair = arguments.filter { !$0.hasPrefix("-") }.prefix(2).joined(separator: " ")
        let blocked = interactive[manager] ?? []
        if blocked.contains(subcommand) || blocked.contains(pair) {
            let shown = blocked.contains(pair) ? pair : subcommand
            return .failure(.needsTerminal("\(program == "zerobrew" ? "zb" : (program as NSString).lastPathComponent) \(shown)"))
        }
        return .success(ConsoleCommand(manager: manager, arguments: arguments))
    }

    /// Words the way a POSIX shell splits them, without expansions.
    static func split(_ line: String) -> Result<[String], ParseError> {
        var words: [String] = []
        var current = ""
        var hasWord = false
        var quote: Character?
        var escaping = false
        for character in line {
            if escaping {
                current.append(character)
                hasWord = true
                escaping = false
                continue
            }
            switch quote {
            case "'":
                if character == "'" { quote = nil } else { current.append(character) }
            case "\"":
                if character == "\"" {
                    quote = nil
                } else if character == "\\" {
                    escaping = true
                } else {
                    current.append(character)
                }
            default:
                if character == "\\" {
                    escaping = true
                } else if character == "'" || character == "\"" {
                    quote = character
                    hasWord = true
                } else if character.isWhitespace {
                    if hasWord { words.append(current) }
                    current = ""
                    hasWord = false
                } else if shellCharacters.contains(character) {
                    return .failure(.shellSyntax(character))
                } else {
                    current.append(character)
                    hasWord = true
                }
            }
        }
        if quote != nil || escaping { return .failure(.unbalancedQuote) }
        if hasWord { words.append(current) }
        return .success(words)
    }

    /// Whether the command can change what's installed, so Hoppery reads its lists again afterwards.
    public var mayChangeInstalled: Bool {
        let readOnly: Set<String> = [
            "info", "abv", "list", "ls", "search", "-S", "outdated", "config", "--version", "-v", "--prefix", "--cellar",
            "--repository", "--repo", "--caskroom", "--cache", "deps", "uses", "leaves", "desc", "options", "doctor",
            "dr", "tap-info", "commands", "help", "--help", "-h", "log", "missing", "shellenv", "--env", "formulae",
            "casks", "home", "cat", "fetch", "-V", "which",
        ]
        guard let subcommand = arguments.first else { return false }
        return !readOnly.contains(subcommand)
    }

    /// The line as the console shows it ("brew info firefox").
    public var displayString: String {
        ([manager == .homebrew ? "brew" : "zb"] + arguments).map(ShellCommand.quote).joined(separator: " ")
    }
}
