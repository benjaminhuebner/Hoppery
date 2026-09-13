//
//  BrewOutputParser+Failure.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.08.26.
//

import BrewCore
import Foundation

extension BrewOutputParser {
    /// The error to throw after the process exited with `exitCode != 0`.
    func failure(exitCode: Int32, command: String, token: String?) -> BrewError {
        Self.failure(errorLines: errorLines, otherLines: recentLines, tool: tool, exitCode: exitCode,
                     command: command, token: token, activity: activity)
    }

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

    /// The friendly error for recognized output, or nil (`failure` then says only what couldn't be done).
    private static func classifiedFailure(
        errorLines: [String],
        otherLines: [String],
        tool: Tool,
        exitCode: Int32,
        command: String,
        token: String?
    ) -> BrewError? {
        // Never Homebrew's short name ("docker-desktop" under "Docker Desktop"); always after "Couldn’t …", so lowercase.
        let name = subject(command: command, token: token)
        func failed(_ message: String) -> BrewError {
            .commandFailed(command: command, exitCode: exitCode, message: message)
        }

        /// Runs the pattern chain over `lines` only.
        func classify(_ lines: [String]) -> BrewError? {
            func find(_ needles: String...) -> String? {
                lines.first { line in
                    let lower = line.lowercased()
                    return needles.contains { lower.contains($0) }
                }
            }

            // Passwords and cancellation.
            if find("no password was provided", "user canceled", "user cancelled", "(-128)") != nil {
                return .userCancelled
            }
            if find("incorrect password attempt") != nil {
                return failed(AdminRunner.passwordNotAccepted)
            }
            if find("a password is required", "a terminal is required to read the password",
                    "no askpass program", "no tty present") != nil {
                return .passwordRequired
            }

            // Homebrew specifics.
            // brew.sh refuses every command until Xcode's license is accepted.
            if find("agreed to the xcode license") != nil {
                return .blocked(.xcodeLicense)
            }
            // Still locked after waiting (`HomebrewLock`).
            if lines.contains(where: HomebrewLock.isLockError) {
                return failed("Couldn’t start because another update is still running. Try again in a moment.")
            }
            if let line = find("there is already an app at", "it seems there is already an app") {
                // Without a package to sit next to, the app in the way is named by its file.
                let app = token == nil
                    ? firstQuoted(in: line).map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? name
                    : name
                return failed("Couldn’t install \(app) because a copy is already in your Applications folder. Choose Keep Up to Date with Hoppery to use your copy.")
            }
            if find("is different from the one being installed") != nil {
                // Adopt refused; Homebrew's line with both versions stays in the output.
                return failed("Couldn’t keep \(name) up to date because your copy is a different version. Move your copy to the Trash, then get it again.")
            }
            // "Refusing to load cask user/tap/name from untrusted tap user/tap.": the model asks about the tap
            // (`TapTrust`), so the message names it instead of Homebrew's `brew trust` fix.
            if let tap = lines.lazy.compactMap(refusedTap(in:)).first {
                return failed(TapTrust.refusal(tap: tap))
            }
            // "Refusing to uninstall <name>", then "because it is required by A and B, which are currently installed."
            // Homebrew's `--ignore-dependencies` way around is never offered.
            if find("refusing to uninstall") != nil {
                let dependents = (lines + otherLines).lazy.compactMap(requiringPackages(in:)).first ?? []
                guard !dependents.isEmpty else {
                    return failed("Couldn’t remove \(name) because other apps or tools need it. Remove them first.")
                }
                let needs = dependents.count == 1 ? "needs" : "need"
                let them = dependents.count == 1 ? "it" : "them"
                return failed("Couldn’t remove \(name) because \(dependents.englishList) \(needs) it. Remove \(them) first.")
            }
            if let line = find("depends on hardware architecture") {
                // "… but you are running {:type=>:intel, :bits=>64}." / "… running arm64."
                let running = line.range(of: "you are running").map { line[$0.upperBound...].lowercased() } ?? ""
                let mac = running.contains("intel") || running.contains("x86")
                    ? "Intel-based Macs"
                    : running.contains("arm") ? "Macs with Apple silicon" : "this Mac"
                return .unsupported("Couldn’t install \(name) because it isn’t available for \(mac).")
            }
            if let line = find("does not run on macos versions older than") {
                let version = line.range(of: #"older than .+$"#, options: .regularExpression)
                    .map { line[$0].dropFirst("older than ".count).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
                return .unsupported("Couldn’t install \(name) because it needs \(version.map { "macOS \($0)" } ?? "a newer version of macOS") or later.")
            }
            if find("does not run on macos versions newer than", "does not run on macos versions other than",
                    "this cask requires macos") != nil {
                return .unsupported("Couldn’t install \(name) because it doesn’t run on this version of macOS.")
            }
            if let line = find("conflicts with") {
                if let match = line.firstMatch(of: #/'([^']+)' conflicts with '([^']+)'/#) {
                    // The engine has no catalog to look up the other one's app name, so it gets its short name.
                    let other = displayName(String(match.output.2))
                    let first = displayName(String(match.output.1))
                    let subject = token.map(displayName) == first ? name : first
                    return failed("Couldn’t install \(subject) while \(other) is installed. Remove \(other) first.")
                }
                return failed("Couldn’t install \(name) because something that’s already installed is in the way.")
            }
            if find("app management permission", "operation not permitted") != nil {
                return failed(AppManagementStatus.refusalMessage)
            }
            if find("checksum mismatch", "sha-256 mismatch", "sha256 mismatch", "reports different checksum") != nil {
                return .verificationFailed("Couldn’t verify the download. Try again later.")
            }

            // zerobrew specifics (an expert-mode source, so its name and Homebrew's words may appear).
            if find("initialization required") != nil {
                return failed("Couldn’t continue because zerobrew isn’t set up yet. Set it up on the Homebrew page, then try again.")
            }
            if find("has no binary artifacts", "only casks with 'binary' artifacts") != nil {
                return .unsupported("Couldn’t install \(name) with zerobrew. Use Homebrew for it instead.")
            }
            if find("is not supported (only homebrew/core)") != nil {
                return .unsupported("Couldn’t install \(name) with zerobrew, which installs only from homebrew/core. Use Homebrew for it instead.")
            }
            if find("link step did not complete", "conflicting files") != nil {
                return failed("Couldn’t finish installing \(name) because other files are in the way.")
            }

            // Not found / not installed.
            if find("no available formula", "no available cask", "no cask with this name", "is unavailable",
                    "no formulae or casks found", "missing formula", "was not found. did you mean") != nil {
                return failed("Couldn’t find \(name). Its source may no longer offer it.")
            }
            if find("is not installed", "no such keg") != nil {
                return failed("Couldn’t find \(name) on this Mac. It may have been removed already.")
            }

            // Network.
            if find("curl: (", "could not resolve host", "failed to connect", "connection timed out", "operation timed out",
                    "network is unreachable", "failed to download resource", "download failed", "network failure",
                    "connection reset", "ssl_connect", "ssl certificate", "error sending request", "dns error",
                    "timed out after") != nil {
                return .network("Couldn’t download it. Check your internet connection and try again.")
            }
            if find("permission denied") != nil {
                return failed("Couldn’t change some files because of their permissions.")
            }
            return nil
        }

        // Error lines decide first, so broad phrases in normal output ("conflicts with") can't hide the actual error.
        // Caveats come last and are informational ("because it conflicts with PostgreSQL"), so they are skipped.
        let context = Array(otherLines.prefix { !$0.hasPrefix("==> Caveats") })
        return classify(errorLines) ?? classify(context)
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

    /// The tap a "Refusing to load cask user/tap/name from untrusted tap user/tap." line names, lower-cased.
    static func refusedTap(in line: String) -> String? {
        guard let match = line.firstMatch(of: #/from untrusted tap ([A-Za-z0-9_.\-]+/[A-Za-z0-9_.\-]+)/#) else {
            return nil
        }
        let tap = String(match.output.1).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        return TapName.isValid(tap) ? tap : nil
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

    /// Removes the tool's prefixes ("Error: firefox: …") and stray whitespace.
    private static func cleaned(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["Error:", "error:", "Warning:"] where text.hasPrefix(prefix) {
            text = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }
        return text
    }
}
