//
//  BrewCommandJSON.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.08.26.
//

import BrewCore
import Foundation

// MARK: - brew info --json=v2 --installed

/// The parts of `brew info --json=v2 --installed` that Hoppery uses.
struct HomebrewInfoResponse: Decodable, Sendable {
    let formulae: [Formula]
    let casks: [Cask]

    enum CodingKeys: String, CodingKey { case formulae, casks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.formulae) || c.contains(.casks) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Neither formulae nor casks present"))
        }
        formulae = c.lenientArray(Formula.self, forKey: .formulae)
        casks = c.lenientArray(Cask.self, forKey: .casks)
    }

    static func decode(_ text: String) throws -> HomebrewInfoResponse {
        try JSONDecoder.brew.decode(HomebrewInfoResponse.self, from: Data(Self.jsonPayload(text).utf8))
    }

    /// Drops anything printed before the JSON object (stray warnings on stdout).
    static func jsonPayload(_ text: String) -> Substring {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return Substring(text) }
        return text[start...]
    }

    struct Formula: Decodable, Sendable {
        struct Keg: Decodable, Sendable {
            let version: String
            let installedOnRequest: Bool?
            let time: Int64?

            enum CodingKeys: String, CodingKey {
                case version, time
                case installedOnRequest = "installed_on_request"
            }
        }

        let name: String
        let fullName: String?
        let tap: String?
        let installed: [Keg]
        let linkedKeg: String?
        /// Other names the rack may have in the Cellar (renamed formulae keep their old rack name).
        let aliases: [String]
        let oldNames: [String]
        /// Homebrew deprecated or disabled it (`HomebrewRetirement`).
        let retirement: String?

        enum CodingKeys: String, CodingKey {
            case name, tap, installed, aliases, deprecated, disabled
            case fullName = "full_name"
            case linkedKeg = "linked_keg"
            case oldNames = "oldnames"
            case deprecationReason = "deprecation_reason"
            case disableReason = "disable_reason"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            fullName = try? c.decodeIfPresent(String.self, forKey: .fullName)
            tap = try? c.decodeIfPresent(String.self, forKey: .tap)
            installed = c.lenientArray(Keg.self, forKey: .installed)
            linkedKeg = try? c.decodeIfPresent(String.self, forKey: .linkedKeg)
            aliases = c.lenientArray(String.self, forKey: .aliases)
            oldNames = c.lenientArray(String.self, forKey: .oldNames)
            retirement = HomebrewRetirement.describe(
                deprecated: (try? c.decodeIfPresent(Bool.self, forKey: .deprecated)) ?? false,
                disabled: (try? c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? false,
                reason: (try? c.decodeIfPresent(String.self, forKey: .disableReason)) ?? (try? c.decodeIfPresent(String.self, forKey: .deprecationReason)) ?? nil
            )
        }

        var allNames: [String] { [name] + aliases + oldNames }

        /// Core formulae by name, tap formulae by full name (that's what `brew outdated` reports, too).
        var canonicalToken: String { HomebrewTokens.formula(name: name, fullName: fullName, tap: tap) }

        /// The linked keg if there is one, else the first installed keg.
        var activeKeg: Keg? {
            if let linkedKeg, let keg = installed.first(where: { $0.version == linkedKeg }) { return keg }
            return installed.first
        }
    }

    struct Cask: Decodable, Sendable {
        let token: String
        let fullToken: String?
        let tap: String?
        /// Caskroom version (stale for apps that update themselves).
        let installed: String?
        let installedTime: Int64?
        let autoUpdates: Bool
        let artifacts: [CaskArtifact]
        let oldTokens: [String]
        /// What Homebrew prints after installing it; some casks say there that `brew upgrade` doesn't work for them
        /// (`HomebrewReinstall`).
        let caveats: String?
        /// The app's name ("Ultimate Vocal Remover"), for an installed cask the catalog doesn't list.
        let displayName: String?
        /// Homebrew deprecated or disabled it (`HomebrewRetirement`).
        let retirement: String?

        enum CodingKeys: String, CodingKey {
            case token, tap, installed, artifacts, caveats, name, deprecated, disabled
            case fullToken = "full_token"
            case oldTokens = "old_tokens"
            case installedTime = "installed_time"
            case autoUpdates = "auto_updates"
            case deprecationReason = "deprecation_reason"
            case disableReason = "disable_reason"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            token = try c.decode(String.self, forKey: .token)
            fullToken = try? c.decodeIfPresent(String.self, forKey: .fullToken)
            tap = try? c.decodeIfPresent(String.self, forKey: .tap)
            installed = try? c.decodeIfPresent(String.self, forKey: .installed)
            installedTime = try? c.decodeIfPresent(Int64.self, forKey: .installedTime)
            autoUpdates = (try? c.decodeIfPresent(Bool.self, forKey: .autoUpdates)) ?? false
            artifacts = c.lenientArray(CaskArtifact.self, forKey: .artifacts)
            oldTokens = c.lenientArray(String.self, forKey: .oldTokens)
            caveats = try? c.decodeIfPresent(String.self, forKey: .caveats)
            displayName = c.lenientArray(String.self, forKey: .name).first { !$0.isEmpty }
            retirement = HomebrewRetirement.describe(
                deprecated: (try? c.decodeIfPresent(Bool.self, forKey: .deprecated)) ?? false,
                disabled: (try? c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? false,
                reason: (try? c.decodeIfPresent(String.self, forKey: .disableReason)) ?? (try? c.decodeIfPresent(String.self, forKey: .deprecationReason)) ?? nil
            )
        }

        var allTokens: [String] { [token] + oldTokens }

        var canonicalToken: String { HomebrewTokens.cask(token: token, fullToken: fullToken, tap: tap) }
    }
}

/// One entry of a cask's `artifacts` (or a receipt's `uninstall_artifacts`). `app` artifacts locate the app:
/// `{"app": ["Firefox.app"], "target": "/Applications/Firefox.app"}` or
/// `{"app": ["Creator.app", {"target": "Sikarugir Creator.app"}]}`. Installers and uninstall steps tell whether
/// Homebrew needs `sudo` for the cask: `{"pkg": ["zoomusInstallerFull.pkg"]}`,
/// `{"uninstall": [{"launchctl": "us.zoom.ZoomDaemon", "pkgutil": "us.zoom.pkg.videomeeting"}]}`.
struct CaskArtifact: Decodable, Sendable, Hashable {
    let appSources: [String]
    /// Explicit target from the artifact options (relative to the app folder, or absolute).
    let appTarget: String?
    /// Absolute install location that `brew info --installed` adds next to the artifact.
    let resolvedTarget: String?
    /// Homebrew runs `sudo` for it when it installs or upgrades the cask: an installer package (`installer -pkg`
    /// runs as root), an `installer` (a script, usually as root, or one the user has to click through), or
    /// uninstall steps that need root. `brew upgrade` runs the old version's uninstall steps before it installs the
    /// new one.
    let needsAdministrator: Bool

    enum CodingKeys: String, CodingKey { case app, target, pkg, installer, uninstall }

    private struct Options: Decodable { let target: String? }

    /// One `uninstall` stanza, e.g. `{"launchctl": "…", "pkgutil": "…", "delete": ["/Applications/zoom.us.app"]}`.
    private struct UninstallSteps: Decodable {
        /// Steps Homebrew always runs with `sudo` (`launchctl` also asks as root whether the service is loaded).
        static let rootSteps: Set<String> = ["launchctl", "pkgutil", "kext", "delete", "rmdir"]
        let needsAdministrator: Bool

        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
        /// `{"script": {"executable": "…", "sudo": true}}`; a script runs as the user unless it says `sudo`.
        private struct Script: Decodable { let sudo: Bool? }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            let present = c.allKeys.filter { (try? c.decodeNil(forKey: $0)) == false }.map(\.stringValue)
            let script = ["script", "early_script"].contains { name in
                (try? c.decodeIfPresent(Script.self, forKey: Key(stringValue: name)))?.sudo == true
            }
            needsAdministrator = script || present.contains(where: Self.rootSteps.contains)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        needsAdministrator = c.contains(.pkg) || c.contains(.installer)
            || c.lenientArray(UninstallSteps.self, forKey: .uninstall).contains(where: \.needsAdministrator)
        var sources: [String] = []
        var target: String?
        if var list = try? c.nestedUnkeyedContainer(forKey: .app) {
            while !list.isAtEnd {
                if let source = try? list.decode(String.self) {
                    sources.append(source)
                } else if let options = try? list.decode(Options.self) {
                    target = options.target ?? target
                } else {
                    _ = try? list.decode(Lenient<String>.self)  // skip an unexpected element
                }
            }
        }
        appSources = sources
        appTarget = target
        resolvedTarget = try? c.decodeIfPresent(String.self, forKey: .target)
    }

    var isApp: Bool { !appSources.isEmpty }

    /// Where the app may live, most specific first.
    func appLocations(home: URL) -> [URL] {
        guard isApp else { return [] }
        var urls: [URL] = []
        if let resolvedTarget, resolvedTarget.hasPrefix("/") { urls.append(URL(fileURLWithPath: resolvedTarget)) }
        let names: [String]
        if let appTarget { names = [appTarget] } else { names = appSources.map { URL(fileURLWithPath: $0).lastPathComponent } }
        for name in names {
            if name.hasPrefix("/") {
                urls.append(URL(fileURLWithPath: name))
            } else if name.hasPrefix("~/") {
                urls.append(URL(filePath: ShellEnvironment.expandingTilde(name, home: home.path)))
            } else {
                urls.append(URL(fileURLWithPath: "/Applications").appending(path: name))
                urls.append(home.appending(path: "Applications").appending(path: name))
            }
        }
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}

enum HomebrewTokens {
    static func formula(name: String, fullName: String?, tap: String?) -> String {
        guard let tap, tap != "homebrew/core", let fullName, !fullName.isEmpty else { return name }
        return fullName
    }

    static func cask(token: String, fullToken: String?, tap: String?) -> String {
        guard let tap, tap != "homebrew/cask", let fullToken, !fullToken.isEmpty else { return token }
        return fullToken
    }
}

// MARK: - brew tap-info --json --installed

/// One tap of `brew tap-info --json --installed`. Package names are full names ("openai/tools/tart"). With the JSON
/// API, homebrew/core and homebrew/cask are listed too (not installed).
struct HomebrewTapInfo: Decodable, Sendable {
    let name: String
    let installed: Bool
    let official: Bool
    /// Official, or trusted with `brew trust`. Absent before Homebrew had tap trust, when every tap loads.
    let trusted: Bool
    let remote: String?
    /// Where the tap's git repository is on this Mac.
    let path: String?
    let formulaNames: [String]
    let caskTokens: [String]

    enum CodingKeys: String, CodingKey {
        case name, installed, official, trusted, remote, path
        case formulaNames = "formula_names"
        case caskTokens = "cask_tokens"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name).lowercased()
        installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? true
        official = (try? c.decodeIfPresent(Bool.self, forKey: .official)) ?? false
        trusted = (try? c.decodeIfPresent(Bool.self, forKey: .trusted)) ?? true
        remote = try? c.decodeIfPresent(String.self, forKey: .remote)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        formulaNames = c.lenientArray(String.self, forKey: .formulaNames)
        caskTokens = c.lenientArray(String.self, forKey: .caskTokens)
    }

    static func decode(_ text: String) throws -> [HomebrewTapInfo] {
        try JSONDecoder.brew.decode([Lenient<HomebrewTapInfo>].self, from: Data(HomebrewInfoResponse.jsonPayload(text).utf8))
            .compactMap(\.value)
    }
}

/// `brew trust --json=v1`: what was trusted one by one, as lower-cased full names.
/// `{"taps": [], "formulae": ["openai/tools/tart"], "casks": [], "commands": []}`.
struct HomebrewTrustList: Decodable, Sendable {
    let formulae: [String]
    let casks: [String]

    enum CodingKeys: String, CodingKey { case formulae, casks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formulae = c.lenientArray(String.self, forKey: .formulae).map { $0.lowercased() }
        casks = c.lenientArray(String.self, forKey: .casks).map { $0.lowercased() }
    }

    static func decode(_ text: String) throws -> HomebrewTrustList {
        try JSONDecoder.brew.decode(HomebrewTrustList.self, from: Data(HomebrewInfoResponse.jsonPayload(text).utf8))
    }
}

// MARK: - brew outdated --json=v2

struct HomebrewOutdatedResponse: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        /// Formulae: full name for tap formulae. Casks: the short token.
        let name: String
        let installedVersions: [String]
        let currentVersion: String
        let pinned: Bool

        enum CodingKeys: String, CodingKey {
            case name, pinned
            case installedVersions = "installed_versions"
            case currentVersion = "current_version"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            installedVersions = (try? c.decodeIfPresent([String].self, forKey: .installedVersions)) ?? []
            currentVersion = try c.decode(String.self, forKey: .currentVersion)
            pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
        }
    }

    let formulae: [Entry]
    let casks: [Entry]

    enum CodingKeys: String, CodingKey { case formulae, casks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.formulae) || c.contains(.casks) else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Neither formulae nor casks present"))
        }
        formulae = c.lenientArray(Entry.self, forKey: .formulae)
        casks = c.lenientArray(Entry.self, forKey: .casks)
    }

    static func decode(_ text: String) throws -> HomebrewOutdatedResponse {
        try JSONDecoder.brew.decode(HomebrewOutdatedResponse.self,
                                    from: Data(HomebrewInfoResponse.jsonPayload(text).utf8))
    }
}

/// Homebrew deprecated a package (it still installs, may go away) or disabled it (it no longer installs or updates).
/// Hoppery's catalog leaves disabled ones out, so an installed one is only known from `brew info --installed`.
enum HomebrewRetirement {
    /// "disabled", "deprecated", or Homebrew's reason ("discontinued", "unsigned" …).
    static func describe(deprecated: Bool, disabled: Bool, reason: String?) -> String? {
        guard deprecated || disabled else { return nil }
        if let reason, !reason.isEmpty { return reason }
        return disabled ? "disabled" : "deprecated"
    }
}
