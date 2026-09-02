//
//  BrewOutputParser+Failure.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.08.26.
//

import BrewCore
import Foundation

extension BrewOutputParser {
    /// Maps tool output to a friendly `BrewError`. The message is shown next to the app it is about, so it says "it";
    /// only a command without a package says "this app" or "this tool".
    /// - Parameters:
    ///   - errorLines: `Error:`/`error:` messages (prefix removed), most relevant last.
    ///   - otherLines: other recent output, searched (up to the caveats) only when no error line matches.
    ///   - activity: what the command did, when the caller knows (a parser's own); otherwise read from `command`.
    static func failure(
        errorLines: [String],
        otherLines: [String],
        tool: Tool,
        exitCode: Int32,
        command: String,
        token: String?,
        activity: Activity? = nil
    ) -> BrewError {
        if let known = classifiedFailure(errorLines: errorLines, otherLines: otherLines, tool: tool, exitCode: exitCode,
                                         command: command, token: token) {
            return known
        }
        // Not recognized: the tool's own line stays out of the message, in `detail` (`technicalDescription`).
        let raw = errorLines.last(where: { !cleaned($0).isEmpty }).map(cleaned)
            ?? otherLines.last(where: { !$0.isEmpty && !$0.hasPrefix("==>") }).map(cleaned)
        let message = if let action = fallbackAction(command: command, token: token, activity: activity) {
            "Couldn’t \(action). Try again."
        } else {
            "Couldn’t finish because \(tool.sourceKind.displayName) stopped. Try again."
        }
        return .commandFailed(command: command, exitCode: exitCode, message: message, detail: raw)
    }

    /// What the failed command was doing, in plain words ("install it", "add the source"), or nil for anything else
    /// (queries, Homebrew's own update and maintenance).
    private static func fallbackAction(command: String, token: String?, activity: Activity?) -> String? {
        let subject = subject(command: command, token: token)
        switch activity {
        case .install: return "install \(subject)"
        case .upgrade: return "update \(subject)"
        case .uninstall: return "remove \(subject)"
        case .maintenance, nil: break
        }
        // "brew install --cask firefox", "/opt/homebrew/bin/brew untap acme/apps", "zb upgrade jq": the first word
        // after the program that isn't an option.
        let subcommand = command.split(separator: " ").dropFirst().first { !$0.hasPrefix("-") }.map(String.init)
        switch subcommand {
        case "install", "reinstall": return "install \(subject)"
        case "upgrade": return "update \(subject)"
        case "uninstall", "remove", "rm": return "remove \(subject)"
        case "tap": return "add the source"
        case "untap": return "remove the source"
        case "trust": return "trust the source"
        default: return nil
        }
    }

    /// "it" for a package (the line sits next to its name), else what the command was about.
    private static func subject(command: String, token: String?) -> String {
        if token != nil { return "it" }
        return command.contains("--formula") ? "this tool" : "this app"
    }

    /// Whether a failure may come from something wrong with Homebrew itself, so `brew doctor` is worth asking
    /// (`HomebrewBackend.repairAfterFailure`): an unrecognized failure, or a permission problem doctor can name.
    /// Not for failures that are already explained and a repair can't change.
    static func needsHealthCheck(errorLines: [String], otherLines: [String], tool: Tool) -> Bool {
        let all = (errorLines + otherLines).map { $0.lowercased() }
        if all.contains(where: { $0.contains("permission denied") || $0.contains("is not writable")
            || $0.contains("could not cleanup old kegs") }) {
            return true
        }
        return classifiedFailure(errorLines: errorLines, otherLines: otherLines, tool: tool, exitCode: 1,
                                 command: "", token: nil) == nil
    }

    /// The short name of a package as Homebrew prints it: "user/tap/firefox" → "firefox", "cask:op" → "op".
    static func displayName(_ token: String) -> String {
        var name = token
        if name.hasPrefix("cask:") { name = String(name.dropFirst(5)) }
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        return name
    }

    private static func firstQuoted(in line: String) -> String? {
        guard let match = line.firstMatch(of: #/['‘’"“”]([^'‘’"“”]+)['‘’"“”]/#) else { return nil }
        return String(match.output.1)
    }

    /// The short names of the packages a "because it is required by A, B and C, which are currently installed."
    /// line names.
    private static func requiringPackages(in line: String) -> [String]? {
        guard let match = line.firstMatch(of: #/required by (.+?), which (?:is|are) currently installed/#) else {
            return nil
        }
        let names = String(match.output.1)
            .replacingOccurrences(of: " and ", with: ", ")
            .split(separator: ",")
            .map { displayName($0.trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
    }
}
