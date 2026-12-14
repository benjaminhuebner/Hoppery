//
//  FormulaeAPIModels.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.07.26.
//

import BrewCore
import Foundation

// Lean, lenient views of formulae.brew.sh JSON. Only the fields Hoppery needs are declared; a single
// malformed entry is dropped instead of failing the whole 20 MB document.

/// One entry of a cask's `artifacts` array: a dict with one artifact key (e.g. `app`, `zap`) whose value is an
/// array of strings and/or stanza dicts, plus an optional resolved `target`.
struct RawArtifact: Decodable {
    var kind: String?
    var strings: [String] = []
    var stanzas: [[String: StringList]] = []
    var target: String?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        for key in container.allKeys {
            if key.stringValue == "target" {
                target = try? container.decode(String.self, forKey: key)
                continue
            }
            guard kind == nil else { continue }
            kind = key.stringValue
            if var list = try? container.nestedUnkeyedContainer(forKey: key) {
                while !list.isAtEnd {
                    if let string = try? list.decode(String.self) {
                        strings.append(string)
                    } else if let stanza = try? list.decode([String: StringList].self) {
                        stanzas.append(stanza)
                    } else if (try? list.decode(SkippedValue.self)) == nil {
                        break
                    }
                }
            } else if let string = try? container.decode(String.self, forKey: key) {
                strings = [string]
            } else if let stanza = try? container.decode([String: StringList].self, forKey: key) {
                stanzas = [stanza]
            }
        }
    }

    /// All values of `field` across the stanza dicts, e.g. every `trash` path of a `zap` artifact.
    func values(_ field: String) -> [String] {
        stanzas.flatMap { $0[field]?.values ?? [] }
    }
}

struct RawCask: Decodable {
    var token: String
    var names: [String] = []
    var desc: String?
    var homepage: String?
    var url: String?
    var version: String?
    var autoUpdates = false
    var deprecated = false
    var disabled = false
    /// Homebrew's reason for `deprecated` ("discontinued", "fails_gatekeeper_check" …).
    var deprecationReason: String?
    var caveats: String?
    /// The download's checksum; "no_check" when the cask has none.
    var sha256: String?
    var macOSRequirement: [String: StringList] = [:]
    var artifacts: [RawArtifact] = []
    var oldTokens: [String] = []
    /// Runs on Linux only (`supported_platforms` lists only Linux, or `depends_on.linux`), e.g. AppImage casks.
    var linuxOnly = false

    var isFont: Bool { token.hasPrefix("font-") }

    private enum CodingKeys: String, CodingKey {
        case token, name, desc, homepage, url, version, caveats, artifacts, deprecated, disabled, sha256
        case autoUpdates = "auto_updates"
        case dependsOn = "depends_on"
        case oldTokens = "old_tokens"
        case supportedPlatforms = "supported_platforms"
        case deprecationReason = "deprecation_reason"
        case disableReason = "disable_reason"
    }

    private enum DependsOnKeys: String, CodingKey { case macos, linux }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = try c.decode(String.self, forKey: .token)
        disabled = (try? c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? false
        let platforms = (try? c.decodeIfPresent(StringList.self, forKey: .supportedPlatforms))?.values ?? []
        let depends = try? c.nestedContainer(keyedBy: DependsOnKeys.self, forKey: .dependsOn)
        linuxOnly = (!platforms.isEmpty && platforms.allSatisfy { $0.contains("linux") }) || depends?.contains(.linux) == true
        // Fonts, disabled and Linux-only casks never reach the store; skip the expensive fields.
        if isFont || disabled || linuxOnly { return }
        names = (try? c.decodeIfPresent(StringList.self, forKey: .name))?.values ?? []
        desc = try? c.decodeIfPresent(String.self, forKey: .desc)
        homepage = try? c.decodeIfPresent(String.self, forKey: .homepage)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        autoUpdates = (try? c.decodeIfPresent(Bool.self, forKey: .autoUpdates)) ?? false
        deprecated = (try? c.decodeIfPresent(Bool.self, forKey: .deprecated)) ?? false
        // A cask disabled from a later date is deprecated until then, with the reason as its disable reason.
        deprecationReason = (try? c.decodeIfPresent(String.self, forKey: .deprecationReason))
            ?? (try? c.decodeIfPresent(String.self, forKey: .disableReason)) ?? nil
        caveats = try? c.decodeIfPresent(String.self, forKey: .caveats)
        sha256 = try? c.decodeIfPresent(String.self, forKey: .sha256)
        if let depends {
            macOSRequirement = (try? depends.decodeIfPresent([String: StringList].self, forKey: .macos)) ?? [:]
        }
        artifacts = (try? c.decodeIfPresent([Lenient<RawArtifact>].self, forKey: .artifacts))?.compactMap(\.value) ?? []
        oldTokens = (try? c.decodeIfPresent(StringList.self, forKey: .oldTokens))?.values ?? []
    }
}

struct RawFormula: Decodable {
    var name: String
    var desc: String?
    var homepage: String?
    var license: String?
    var stableVersion: String?
    var stableURL: String?
    var dependencies: [String] = []
    var caveats: String?
    var deprecated = false
    var disabled = false
    var aliases: [String] = []
    var oldNames: [String] = []
    var minimumMacOS: String?
    /// Has a `linux` requirement. `maximum_macos` doesn't count: it is usually build-only and bottles exist.
    var requiresLinux = false

    private enum CodingKeys: String, CodingKey {
        case name, desc, homepage, license, versions, urls, dependencies, caveats, deprecated, disabled, aliases
        case requirements
        case oldNames = "oldnames"
    }

    private enum VersionKeys: String, CodingKey { case stable }
    private enum URLKeys: String, CodingKey { case stable }
    private enum StableURLKeys: String, CodingKey { case url }

    struct Requirement: Decodable {
        var name: String?
        var version: String?
        private enum CodingKeys: String, CodingKey { case name, version }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
            version = try? c.decodeIfPresent(String.self, forKey: .version)
        }
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        disabled = (try? c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? false
        if disabled { return }
        desc = try? c.decodeIfPresent(String.self, forKey: .desc)
        homepage = try? c.decodeIfPresent(String.self, forKey: .homepage)
        license = try? c.decodeIfPresent(String.self, forKey: .license)
        if let versions = try? c.nestedContainer(keyedBy: VersionKeys.self, forKey: .versions) {
            stableVersion = try? versions.decodeIfPresent(String.self, forKey: .stable)
        }
        if let urls = try? c.nestedContainer(keyedBy: URLKeys.self, forKey: .urls),
           let stable = try? urls.nestedContainer(keyedBy: StableURLKeys.self, forKey: .stable) {
            stableURL = try? stable.decodeIfPresent(String.self, forKey: .url)
        }
        dependencies = (try? c.decodeIfPresent(StringList.self, forKey: .dependencies))?.values ?? []
        caveats = try? c.decodeIfPresent(String.self, forKey: .caveats)
        deprecated = (try? c.decodeIfPresent(Bool.self, forKey: .deprecated)) ?? false
        aliases = (try? c.decodeIfPresent(StringList.self, forKey: .aliases))?.values ?? []
        oldNames = (try? c.decodeIfPresent(StringList.self, forKey: .oldNames))?.values ?? []
        let requirements = (try? c.decodeIfPresent([Lenient<Requirement>].self, forKey: .requirements))?.compactMap(\.value) ?? []
        minimumMacOS = requirements.first { $0.name == "macos" && $0.version?.nonBlank != nil }?.version
        requiresLinux = requirements.contains { $0.name == "linux" }
    }
}
