//
//  HomebrewDoctor.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.10.26.
//

import BrewCore
import Foundation

/// `brew doctor --json` and what Hoppery does about its findings.
///
/// The JSON is `{"tier": 1, "findings": [{"text", "tier", "affects", "links", "remediation": {"commands", "text"}}]}`.
/// Homebrew calls it "not a contract", so it is decoded leniently, and anything that doesn't decode means "nothing to
/// do". Findings carry no check name, so they are told apart by the first words of their text.
///
/// What Hoppery does with a finding (`remedy(for:context:)`):
/// - Runs a repair only from a short allowlist, as argv, never a command line from the finding: `brew cleanup
///   --prune-prefix` for broken symlinks, `brew install --as-dependency` for missing homebrew/core dependencies (a
///   tap's full name would trust that tap's package on the way, which is the user's decision).
/// - Runs administrator repairs it writes itself, with quoted paths checked to be Homebrew's own (`administratorFix`):
///   `chown`/`chmod` of unwritable folders, `mkdir` of missing ones, `chown` of the Caskroom, the sticky bit on
///   `/private/tmp`.
/// - Turns what matters and can't be repaired here into a `HomebrewNotice`: missing or outdated command line tools,
///   outdated Xcode, an unsupported macOS or Mac.
/// - Only logs everything else, on purpose also `brew link` (a keg may be unlinked on purpose), anything that
///   deletes, changes git or runs `sudo`, `brew trust`, and Xcode's license (`BackendBlocker.xcodeLicense`).
struct DoctorReport: Decodable, Sendable, Equatable {
    struct Finding: Decodable, Sendable, Equatable {
        var text: String
        var commands: [String]

        enum CodingKeys: String, CodingKey { case text, remediation }
        enum RemediationKeys: String, CodingKey { case commands }

        init(text: String, commands: [String] = []) {
            self.text = text
            self.commands = commands
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(String.self, forKey: .text)
            // `remediation` is an object, null, or (older Homebrew) a string.
            let remediation = try? c.nestedContainer(keyedBy: RemediationKeys.self, forKey: .remediation)
            commands = remediation?.lenientArray(String.self, forKey: .commands) ?? []
        }

        /// The first line of the text, for the console.
        var headline: String {
            text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? text
        }

        /// The list Homebrew puts under a heading: lines indented by two spaces.
        var listedItems: [String] {
            text.split(whereSeparator: \.isNewline).dropFirst()
                .filter { $0.hasPrefix("  ") }
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
    }

    var findings: [Finding]

    enum CodingKeys: String, CodingKey { case findings }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.findings) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "No findings"))
        }
        findings = c.lenientArray(Finding.self, forKey: .findings)
    }

    /// The report in `brew doctor --json`'s output, or nil when it isn't there (an older Homebrew without `--json`
    /// prints an error instead; anything else unexpected counts the same).
    static func decode(_ output: String) -> DoctorReport? {
        guard let start = output.firstIndex(of: "{") else { return nil }
        return try? JSONDecoder.brew.decode(DoctorReport.self, from: Data(output[start...].utf8))
    }
}

/// A repair that needs administrator rights, as a script Hoppery wrote itself.
struct AdministratorFix: Sendable, Equatable {
    /// A POSIX shell snippet; every path and the user name are quoted with `ShellCommand.quote`.
    var script: String
    /// For the console and the password prompt.
    var summary: String
}

enum HomebrewDoctor {
    /// What Hoppery does about one finding.
    enum Remedy: Sendable, Equatable {
        /// A repair from the allowlist, run as `brew <arguments>` in Hoppery's environment.
        case brew([String], summary: String)
        /// A repair that needs administrator rights.
        case administrator(AdministratorFix)
        /// Something to tell the user.
        case notice(HomebrewNotice)
        /// Written to the console, nothing else.
        case log
    }

    /// Where Homebrew lives on this Mac, to check that a repair touches only Homebrew's own folders.
    struct Context: Sendable, Equatable {
        /// `/opt/homebrew` or `/usr/local`.
        var prefix: String
        var home: String
        var user: String

        static func live(brewPath: String) -> Context {
            Context(prefix: HomebrewFilesystem.prefix(forBrewAt: brewPath).path,
                    home: ShellEnvironment.homeDirectory.path, user: NSUserName())
        }

        /// The folders a permission repair may change: the prefix, and Homebrew's cache and logs in the home folder.
        var repairableRoots: [String] {
            [prefix, home + "/Library/Caches/Homebrew", home + "/Library/Logs/Homebrew"]
        }
    }

    static func remedy(for finding: DoctorReport.Finding, context: Context) -> Remedy {
        let text = finding.text
        if text.hasPrefix("Broken symlinks were found") {
            return .brew(["cleanup", "--prune-prefix"], summary: "Removed broken links in Homebrew’s folder")
        }
        if text.hasPrefix("Some installed formulae or casks are missing dependencies") {
            return missingDependencies(finding).map {
                .brew(["install", "--as-dependency"] + $0,
                      summary: "Installed missing dependencies: \($0.joined(separator: ", "))")
            } ?? .log
        }
        if text.hasPrefix("The following directories are not writable by your user") {
            return administratorFix(paths: finding.listedItems, context: context, creating: false).map(Remedy.administrator) ?? .log
        }
        if text.hasPrefix("The following directories do not exist") {
            return administratorFix(paths: finding.listedItems, context: context, creating: true).map(Remedy.administrator) ?? .log
        }
        if text.hasPrefix("The staging path "), let path = stagingPath(in: text, context: context),
           path == context.prefix + "/Caskroom",
           let user = validUser(context.user) {
            return .administrator(AdministratorFix(
                script: "/usr/sbin/chown -R \(ShellCommand.quote(user)) \(ShellCommand.quote(path))",
                summary: "Gave \(user) back Homebrew’s app folder (\(path))"))
        }
        if text.contains("is world-writable but does not have the sticky bit set") {
            let path = String(text.prefix { !$0.isWhitespace })
            guard path == "/private/tmp" || path == "/tmp" else { return .log }
            return .administrator(AdministratorFix(script: "/bin/chmod +t /private/tmp",
                                                   summary: "Protected the shared temporary folder (/private/tmp)"))
        }
        if text.hasPrefix("No developer tools installed") { return .notice(.developerToolsMissing) }
        if text.hasPrefix("Your Command Line Tools are too outdated") { return .notice(.developerToolsOutdated) }
        if text.hasPrefix("Your Xcode ("), text.contains("is too outdated") { return .notice(.xcodeOutdated) }
        if text.hasPrefix("You are using macOS") {
            if text.contains("Intel x86_64") { return .notice(.intelUnsupported) }
            if text.contains("old version") { return .notice(.macOSUnsupported) }
        }
        return .log
    }

    /// The names in "brew install --as-dependency a b" when all are homebrew/core formulae.
    static func missingDependencies(_ finding: DoctorReport.Finding) -> [String]? {
        let prefix = "brew install --as-dependency "
        guard let command = finding.commands.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let names = command.dropFirst(prefix.count).split(separator: " ").map(String.init)
        guard !names.isEmpty,
              names.allSatisfy({ !$0.contains("/") && (try? PackageToken.validated($0)) == $0 }) else { return nil }
        return names
    }

    /// `chown -R <user> …` (and `chmod u+w …`, or first `mkdir -p …`) for `paths`, when every one is an absolute,
    /// normalized path inside Homebrew's folders (`Context.repairableRoots`) and isn't a link to somewhere else.
    /// Nil otherwise: then nothing runs.
    static func administratorFix(paths: [String], context: Context, creating: Bool) -> AdministratorFix? {
        guard !paths.isEmpty, let user = validUser(context.user) else { return nil }
        for path in paths {
            guard isRepairable(path, context: context) else { return nil }
            // An existing folder must really be where it says (no link out of Homebrew's folders).
            if !creating, URL(fileURLWithPath: path).resolvingSymlinksInPath().path != path { return nil }
        }
        let quoted = paths.map(ShellCommand.quote).joined(separator: " ")
        let owner = ShellCommand.quote(user)
        if creating {
            return AdministratorFix(script: "/bin/mkdir -p \(quoted) && /usr/sbin/chown -R \(owner) \(quoted)",
                                    summary: "Created Homebrew’s missing folders for \(user)")
        }
        return AdministratorFix(script: "/usr/sbin/chown -R \(owner) \(quoted) && /bin/chmod u+w \(quoted)",
                                summary: "Gave \(user) back Homebrew’s folders")
    }

    static func isRepairable(_ path: String, context: Context) -> Bool {
        guard path.hasPrefix("/"), (path as NSString).standardizingPath == path,
              !path.contains("//"), path.count > 1 else { return false }
        // `/usr/local` itself holds more than Homebrew's files; only its Homebrew folders are repaired.
        if path == "/usr/local" || path == context.home { return false }
        return context.repairableRoots.contains { root in path == root || path.hasPrefix(root + "/") }
    }

    /// "The staging path ~/x is not writable …" → "/Users/me/x".
    static func stagingPath(in text: String, context: Context) -> String? {
        guard let start = text.range(of: "The staging path "), let end = text.range(of: " is not writable") else { return nil }
        return ShellEnvironment.expandingTilde(String(text[start.upperBound..<end.lowerBound]), home: context.home)
    }

    /// The account name, when it is one (`chown` gets it quoted anyway).
    static func validUser(_ user: String) -> String? {
        guard !user.isEmpty, user.count <= 255, !user.hasPrefix("-"),
              user.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else { return nil }
        return user
    }
}
