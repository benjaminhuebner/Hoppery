//
//  CaskFlow.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.08.26.
//

import BrewCore
import Foundation

/// Normalized CaskFlow data (https://github.com/alielsokary/CaskFlow, MIT): categories, bundle ids from real
/// app bundles, which tokens have an extracted icon, and when each cask first appeared.
struct CaskFlowData: Codable, Sendable, Hashable {
    struct Identity: Codable, Sendable, Hashable {
        var bundleName: String
        var bundleIdentifier: String
    }

    /// Cask token → Hoppery categories (primary first).
    var categories: [String: [AppCategory]] = [:]
    /// Cask token → bundles found inside the cask.
    var identities: [String: [Identity]] = [:]
    /// Tokens with an icon on the CaskFlow CDN. Nil when unknown.
    var iconTokens: Set<String>?

    static let empty = CaskFlowData()

    /// The bundle id of the cask's main app: the identity whose bundle matches an app artifact, else the first.
    func bundleIdentifier(for token: String, appArtifacts: [String]) -> String? {
        guard let list = identities[token], !list.isEmpty else { return nil }
        let usable = list.filter { HomebrewNormalizer.isPlausibleBundleID($0.bundleIdentifier) }
        let artifacts = Set(appArtifacts.map { $0.lowercased() })
        return (usable.first { artifacts.contains($0.bundleName.lowercased()) } ?? usable.first)?.bundleIdentifier
    }
}

enum CaskFlow {
    private struct CategoriesDocument: Decodable {
        struct Assignment: Decodable {
            var primary: String?
            var secondary: [String]?
        }
        struct RawIdentity: Decodable {
            var bundleName: String?
            var bundleIdentifier: String?
        }
        var tokenToCategory: [String: Lenient<Assignment>]?
        var appIdentities: [String: [Lenient<RawIdentity>]]?
        var iconTokens: [String]?
    }

    private struct AddedDatesDocument: Decodable {
        var tokenAddedDates: [String: String]?
    }

    static func decodeCategories(_ data: Data) throws -> CaskFlowData {
        let document = try JSONDecoder.brew.decode(CategoriesDocument.self, from: data)
        var result = CaskFlowData()
        for (token, assignment) in document.tokenToCategory ?? [:] {
            guard let assignment = assignment.value else { continue }
            let keys = [assignment.primary].compactMap { $0 } + (assignment.secondary ?? [])
            var mapped: [AppCategory] = []
            for key in keys {
                if let category = CategoryMapper.caskFlowCategory(key), !mapped.contains(category) {
                    mapped.append(category)
                }
            }
            if !mapped.isEmpty { result.categories[token] = mapped }
        }
        for (token, list) in document.appIdentities ?? [:] {
            let identities = list.compactMap(\.value).compactMap { raw -> CaskFlowData.Identity? in
                guard let id = raw.bundleIdentifier?.nonBlank else { return nil }
                return CaskFlowData.Identity(bundleName: raw.bundleName ?? "", bundleIdentifier: id)
            }
            if !identities.isEmpty { result.identities[token] = identities }
        }
        if let icons = document.iconTokens, !icons.isEmpty {
            result.iconTokens = Set(icons)
        }
        return result
    }

    static func decodeAddedDates(_ data: Data) throws -> [String: Date] {
        let document = try JSONDecoder.brew.decode(AddedDatesDocument.self, from: data)
        var dates: [String: Date] = [:]
        dates.reserveCapacity(document.tokenAddedDates?.count ?? 0)
        for (token, string) in document.tokenAddedDates ?? [:] {
            if let date = ISODate.parse(string) { dates[token] = date }
        }
        return dates
    }
}
