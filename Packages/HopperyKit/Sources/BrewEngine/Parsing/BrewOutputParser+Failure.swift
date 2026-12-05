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

    /// Maps tool output to a friendly `BrewError`, worded with "it" since it shows next to its app. `errorLines` are
    /// `Error:` messages without prefix, most relevant last; `otherLines` are searched only when none matches;
    /// `activity` defaults to what `command` did.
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
        let message = fallbackMessage(command: command, token: token, activity: activity)
            ?? String(localized: "Couldn’t finish because \(tool.sourceKind.displayName) stopped. Try again.",
                      bundle: #bundle)
        return .commandFailed(command: command, exitCode: exitCode, message: message, detail: raw)
    }

    /// What the failed command couldn't do, in plain words ("Couldn’t install it."), or nil for anything else
    /// (queries, Homebrew's own update and maintenance).
    private static func fallbackMessage(command: String, token: String?, activity: Activity?) -> String? {
        let subject = subject(command: command, token: token)
        func install() -> String {
            subject.say(String(localized: "Couldn’t install it. Try again.", bundle: #bundle),
                        tool: String(localized: "Couldn’t install this tool. Try again.", bundle: #bundle),
                        app: String(localized: "Couldn’t install this app. Try again.", bundle: #bundle))
        }
        func update() -> String {
            subject.say(String(localized: "Couldn’t update it. Try again.", bundle: #bundle),
                        tool: String(localized: "Couldn’t update this tool. Try again.", bundle: #bundle),
                        app: String(localized: "Couldn’t update this app. Try again.", bundle: #bundle))
        }
        func remove() -> String {
            subject.say(String(localized: "Couldn’t remove it. Try again.", bundle: #bundle),
                        tool: String(localized: "Couldn’t remove this tool. Try again.", bundle: #bundle),
                        app: String(localized: "Couldn’t remove this app. Try again.", bundle: #bundle))
        }
        switch activity {
        case .install: return install()
        case .upgrade: return update()
        case .uninstall: return remove()
        case .maintenance, nil: break
        }
        // "brew install --cask firefox", "/opt/homebrew/bin/brew untap acme/apps", "zb upgrade jq": the first word
        // after the program that isn't an option.
        let subcommand = command.split(separator: " ").dropFirst().first { !$0.hasPrefix("-") }.map(String.init)
        switch subcommand {
        case "install", "reinstall": return install()
        case "upgrade": return update()
        case "uninstall", "remove", "rm": return remove()
        case "tap": return String(localized: "Couldn’t add the source. Try again.", bundle: #bundle)
        case "untap": return String(localized: "Couldn’t remove the source. Try again.", bundle: #bundle)
        case "trust": return String(localized: "Couldn’t trust the source. Try again.", bundle: #bundle)
        default: return nil
        }
    }

    /// Who a failure line is about.
    private enum Subject {
        /// "it": the line sits next to the package's name.
        case package
        /// "this tool" or "this app": what a command without a package was about.
        case tool, app

        /// The sentence for this subject. Each is a whole sentence, since other languages word them differently.
        func say(_ package: @autoclosure () -> String, tool: @autoclosure () -> String,
                 app: @autoclosure () -> String) -> String {
            switch self {
            case .package: package()
            case .tool: tool()
            case .app: app()
            }
        }
    }

    private static func subject(command: String, token: String?) -> Subject {
        if token != nil { return .package }
        return command.contains("--formula") ? .tool : .app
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
        // Never Homebrew's short name ("docker-desktop" under "Docker Desktop").
        let subject = subject(command: command, token: token)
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
                return failed(String(localized: "Couldn’t start because another update is still running. Try again in a moment.", bundle: #bundle))
            }
            if let line = find("there is already an app at", "it seems there is already an app") {
                // Without a package to sit next to, the app in the way is named by its file.
                if token == nil,
                   let app = firstQuoted(in: line).map({ URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }) {
                    return failed(String(localized: "Couldn’t install \(app) because a copy is already in your Applications folder. Choose Keep Up to Date with Hoppery to use your copy.", bundle: #bundle))
                }
                return failed(subject.say(
                    String(localized: "Couldn’t install it because a copy is already in your Applications folder. Choose Keep Up to Date with Hoppery to use your copy.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool because a copy is already in your Applications folder. Choose Keep Up to Date with Hoppery to use your copy.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app because a copy is already in your Applications folder. Choose Keep Up to Date with Hoppery to use your copy.", bundle: #bundle)))
            }
            if find("is different from the one being installed") != nil {
                // Adopt refused; Homebrew's line with both versions stays in the output.
                return failed(subject.say(
                    String(localized: "Couldn’t keep it up to date because your copy is a different version. Move your copy to the Trash, then get it again.", bundle: #bundle),
                    tool: String(localized: "Couldn’t keep this tool up to date because your copy is a different version. Move your copy to the Trash, then get it again.", bundle: #bundle),
                    app: String(localized: "Couldn’t keep this app up to date because your copy is a different version. Move your copy to the Trash, then get it again.", bundle: #bundle)))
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
                    return failed(subject.say(
                        String(localized: "Couldn’t remove it because other apps or tools need it. Remove them first.", bundle: #bundle),
                        tool: String(localized: "Couldn’t remove this tool because other apps or tools need it. Remove them first.", bundle: #bundle),
                        app: String(localized: "Couldn’t remove this app because other apps or tools need it. Remove them first.", bundle: #bundle)))
                }
                let list = dependents.sentenceList
                if dependents.count == 1 {
                    return failed(subject.say(
                        String(localized: "Couldn’t remove it because \(list) needs it. Remove \(list) first.", bundle: #bundle),
                        tool: String(localized: "Couldn’t remove this tool because \(list) needs it. Remove \(list) first.", bundle: #bundle),
                        app: String(localized: "Couldn’t remove this app because \(list) needs it. Remove \(list) first.", bundle: #bundle)))
                }
                return failed(subject.say(
                    String(localized: "Couldn’t remove it because \(list) need it. Remove them first.", bundle: #bundle),
                    tool: String(localized: "Couldn’t remove this tool because \(list) need it. Remove them first.", bundle: #bundle),
                    app: String(localized: "Couldn’t remove this app because \(list) need it. Remove them first.", bundle: #bundle)))
            }
            if let line = find("depends on hardware architecture") {
                // "… but you are running {:type=>:intel, :bits=>64}." / "… running arm64."
                let running = line.range(of: "you are running").map { line[$0.upperBound...].lowercased() } ?? ""
                if running.contains("intel") || running.contains("x86") {
                    return .unsupported(subject.say(
                        String(localized: "Couldn’t install it because it isn’t available for Intel-based Macs.", bundle: #bundle),
                        tool: String(localized: "Couldn’t install this tool because it isn’t available for Intel-based Macs.", bundle: #bundle),
                        app: String(localized: "Couldn’t install this app because it isn’t available for Intel-based Macs.", bundle: #bundle)))
                }
                if running.contains("arm") {
                    return .unsupported(subject.say(
                        String(localized: "Couldn’t install it because it isn’t available for Macs with Apple silicon.", bundle: #bundle),
                        tool: String(localized: "Couldn’t install this tool because it isn’t available for Macs with Apple silicon.", bundle: #bundle),
                        app: String(localized: "Couldn’t install this app because it isn’t available for Macs with Apple silicon.", bundle: #bundle)))
                }
                return .unsupported(subject.say(
                    String(localized: "Couldn’t install it because it isn’t available for this Mac.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool because it isn’t available for this Mac.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app because it isn’t available for this Mac.", bundle: #bundle)))
            }
            if let line = find("does not run on macos versions older than") {
                let version = line.range(of: #"older than .+$"#, options: .regularExpression)
                    .map { line[$0].dropFirst("older than ".count).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
                if let version {
                    return .unsupported(subject.say(
                        String(localized: "Couldn’t install it because it needs macOS \(version) or later.", bundle: #bundle),
                        tool: String(localized: "Couldn’t install this tool because it needs macOS \(version) or later.", bundle: #bundle),
                        app: String(localized: "Couldn’t install this app because it needs macOS \(version) or later.", bundle: #bundle)))
                }
                return .unsupported(subject.say(
                    String(localized: "Couldn’t install it because it needs a newer version of macOS.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool because it needs a newer version of macOS.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app because it needs a newer version of macOS.", bundle: #bundle)))
            }
            if find("does not run on macos versions newer than", "does not run on macos versions other than",
                    "this cask requires macos") != nil {
                return .unsupported(subject.say(
                    String(localized: "Couldn’t install it because it doesn’t run on this version of macOS.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool because it doesn’t run on this version of macOS.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app because it doesn’t run on this version of macOS.", bundle: #bundle)))
            }
            if let line = find("conflicts with") {
                if let match = line.firstMatch(of: #/'([^']+)' conflicts with '([^']+)'/#) {
                    // The engine has no catalog to look up the other one's app name, so it gets its short name.
                    let other = displayName(String(match.output.2))
                    let first = displayName(String(match.output.1))
                    guard token.map(displayName) == first else {
                        return failed(String(localized: "Couldn’t install \(first) while \(other) is installed. Remove \(other) first.", bundle: #bundle))
                    }
                    return failed(subject.say(
                        String(localized: "Couldn’t install it while \(other) is installed. Remove \(other) first.", bundle: #bundle),
                        tool: String(localized: "Couldn’t install this tool while \(other) is installed. Remove \(other) first.", bundle: #bundle),
                        app: String(localized: "Couldn’t install this app while \(other) is installed. Remove \(other) first.", bundle: #bundle)))
                }
                return failed(subject.say(
                    String(localized: "Couldn’t install it because something that’s already installed is in the way.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool because something that’s already installed is in the way.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app because something that’s already installed is in the way.", bundle: #bundle)))
            }
            if find("app management permission", "operation not permitted") != nil {
                return failed(AppManagementStatus.refusalMessage)
            }
            if find("checksum mismatch", "sha-256 mismatch", "sha256 mismatch", "reports different checksum") != nil {
                return .verificationFailed(String(localized: "Couldn’t verify the download. Try again later.", bundle: #bundle))
            }

            // zerobrew specifics (an expert-mode source, so its name and Homebrew's words may appear).
            if find("initialization required") != nil {
                return failed(String(localized: "Couldn’t continue because zerobrew isn’t set up yet. Set it up on the Homebrew page, then try again.", bundle: #bundle))
            }
            if find("has no binary artifacts", "only casks with 'binary' artifacts") != nil {
                return .unsupported(subject.say(
                    String(localized: "Couldn’t install it with zerobrew. Use Homebrew for it instead.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool with zerobrew. Use Homebrew for it instead.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app with zerobrew. Use Homebrew for it instead.", bundle: #bundle)))
            }
            if find("is not supported (only homebrew/core)") != nil {
                return .unsupported(subject.say(
                    String(localized: "Couldn’t install it with zerobrew, which installs only from homebrew/core. Use Homebrew for it instead.", bundle: #bundle),
                    tool: String(localized: "Couldn’t install this tool with zerobrew, which installs only from homebrew/core. Use Homebrew for it instead.", bundle: #bundle),
                    app: String(localized: "Couldn’t install this app with zerobrew, which installs only from homebrew/core. Use Homebrew for it instead.", bundle: #bundle)))
            }
            if find("link step did not complete", "conflicting files") != nil {
                return failed(subject.say(
                    String(localized: "Couldn’t finish installing it because other files are in the way.", bundle: #bundle),
                    tool: String(localized: "Couldn’t finish installing this tool because other files are in the way.", bundle: #bundle),
                    app: String(localized: "Couldn’t finish installing this app because other files are in the way.", bundle: #bundle)))
            }

            // Not found / not installed.
            if find("no available formula", "no available cask", "no cask with this name", "is unavailable",
                    "no formulae or casks found", "missing formula", "was not found. did you mean") != nil {
                return failed(subject.say(
                    String(localized: "Couldn’t find it. Its source may no longer offer it.", bundle: #bundle),
                    tool: String(localized: "Couldn’t find this tool. Its source may no longer offer it.", bundle: #bundle),
                    app: String(localized: "Couldn’t find this app. Its source may no longer offer it.", bundle: #bundle)))
            }
            if find("is not installed", "no such keg") != nil {
                return failed(subject.say(
                    String(localized: "Couldn’t find it on this Mac. It may have been removed already.", bundle: #bundle),
                    tool: String(localized: "Couldn’t find this tool on this Mac. It may have been removed already.", bundle: #bundle),
                    app: String(localized: "Couldn’t find this app on this Mac. It may have been removed already.", bundle: #bundle)))
            }

            // Network.
            if find("curl: (", "could not resolve host", "failed to connect", "connection timed out", "operation timed out",
                    "network is unreachable", "failed to download resource", "download failed", "network failure",
                    "connection reset", "ssl_connect", "ssl certificate", "error sending request", "dns error",
                    "timed out after") != nil {
                return .network(String(localized: "Couldn’t download it. Check your internet connection and try again.", bundle: #bundle))
            }
            if find("permission denied") != nil {
                return failed(String(localized: "Couldn’t change some files because of their permissions.", bundle: #bundle))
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
