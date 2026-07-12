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
