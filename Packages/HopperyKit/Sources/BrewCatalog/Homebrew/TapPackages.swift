//
//  TapPackages.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.11.26.
//

import BrewCore
import Foundation

/// Reads third-party tap packages from `brew info --json=v2` output (`TapCatalog.details`), normalized like API
/// packages but named `user/repository/token`, since the short token may be one of Homebrew's own packages.
enum TapPackages {
    /// A tap package with the full name it is installed by. `package.token` stays the short token, which the
    /// normalizer's rules (fonts, developer runtimes) look at.
    struct Entry: Sendable {
        let fullName: String
        let package: HomebrewPackage
        /// A font, or disabled or Linux-only: never in the store.
        let isHidden: Bool
    }

    /// The packages of one `brew info --json=v2` document, by lower-cased full name.
    static func decode(_ data: Data) -> [String: Entry] {
        guard let document = try? JSONDecoder.brew.decode(Document.self, from: data) else { return [:] }
        var entries: [String: Entry] = [:]
        for cask in document.casks.compactMap(\.value) {
            guard let fullName = cask.fullName else { continue }
            entries[fullName.lowercased()] = Entry(
                fullName: fullName, package: HomebrewNormalizer.normalize(cask.raw),
                isHidden: cask.raw.isFont || cask.raw.disabled || cask.raw.linuxOnly)
        }
        for formula in document.formulae.compactMap(\.value) {
            guard let fullName = formula.fullName else { continue }
            entries[fullName.lowercased()] = Entry(
                fullName: fullName, package: HomebrewNormalizer.normalize(formula.raw),
                isHidden: formula.raw.disabled || formula.raw.requiresLinux)
        }
        return entries
    }

    private struct Document: Decodable {
        let formulae: [Lenient<Formula>]
        let casks: [Lenient<Cask>]

        enum CodingKeys: String, CodingKey { case formulae, casks }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            formulae = (try? c.decodeIfPresent([Lenient<Formula>].self, forKey: .formulae)) ?? []
            casks = (try? c.decodeIfPresent([Lenient<Cask>].self, forKey: .casks)) ?? []
        }
    }

    /// A cask entry: the API fields plus `full_token`.
    private struct Cask: Decodable {
        let raw: RawCask
        let fullName: String?

        enum CodingKeys: String, CodingKey { case fullToken = "full_token" }

        init(from decoder: any Decoder) throws {
            raw = try RawCask(from: decoder)
            fullName = try? decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .fullToken)
        }
    }

    /// A formula entry: the API fields plus `full_name`.
    private struct Formula: Decodable {
        let raw: RawFormula
        let fullName: String?

        enum CodingKeys: String, CodingKey { case fullName = "full_name" }

        init(from decoder: any Decoder) throws {
            raw = try RawFormula(from: decoder)
            fullName = try? decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .fullName)
        }
    }
}
