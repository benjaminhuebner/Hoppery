//
//  HomebrewFilesystem.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.08.26.
//

import BrewCore
import Foundation

/// Reads installed packages straight from the Caskroom and Cellar.
///
/// Used for packages `brew info --installed` leaves out (formulae from untrusted taps fail to load and are
/// silently skipped by Homebrew 7) and as a full fallback when the JSON query fails.
struct HomebrewFilesystem: Sendable {
    /// Homebrew prefix, e.g. /opt/homebrew or /usr/local.
    let prefix: URL
    let home: URL
    /// Reads an installed app's Info.plist; tests pass their own.
    var readApp: @Sendable (URL) -> AppBundleInfo? = { AppBundleReader.read(at: $0) }

    private struct ReceiptSource: Decodable { let tap: String? }

    private struct CaskReceipt: Decodable {
        let time: Int64?
        let source: ReceiptSource?
        let uninstallArtifacts: [CaskArtifact]

        enum CodingKeys: String, CodingKey {
            case time, source
            case uninstallArtifacts = "uninstall_artifacts"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            time = try? c.decodeIfPresent(Int64.self, forKey: .time)
            source = try? c.decodeIfPresent(ReceiptSource.self, forKey: .source)
            uninstallArtifacts = c.lenientArray(CaskArtifact.self, forKey: .uninstallArtifacts)
        }
    }

    private struct FormulaReceipt: Decodable {
        let installedOnRequest: Bool?
        let time: Int64?
        let source: ReceiptSource?

        enum CodingKeys: String, CodingKey {
            case time, source
            case installedOnRequest = "installed_on_request"
        }
    }

    /// Prefix for a brew executable: `/opt/homebrew/bin/brew` → `/opt/homebrew`.
    static func prefix(forBrewAt path: String) -> URL {
        URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Casks in the Caskroom whose short token isn't in `known`.
    func casks(excluding known: Set<String>) -> [InstalledPackage] {
        let fm = FileManager.default
        let caskroom = prefix.appending(path: "Caskroom").path
        return fm.subdirectoryNames(atPath: caskroom).sorted().compactMap { token -> InstalledPackage? in
            guard !known.contains(token) else { return nil }
            let dir = (caskroom as NSString).appendingPathComponent(token)
            let versions = fm.subdirectoryNames(atPath: dir)
            guard let version = Self.newest(versions) else { return nil }
            let receiptPath = (dir as NSString).appendingPathComponent(".metadata/INSTALL_RECEIPT.json")
            let receipt = (try? Data(contentsOf: URL(fileURLWithPath: receiptPath)))
                .flatMap { try? JSONDecoder.brew.decode(CaskReceipt.self, from: $0) }
            let canonical = HomebrewTokens.cask(token: token,
                                                fullToken: receipt?.source?.tap.map { "\($0)/\(token)" },
                                                tap: receipt?.source?.tap)
            let app = HomebrewMapping.appBundle(for: receipt?.uninstallArtifacts ?? [], home: home,
                                                readApp: readApp)
            return InstalledPackage(
                appID: .cask(canonical),
                sourceID: .homebrew,
                token: canonical,
                kind: .cask,
                installedVersion: app?.version ?? VersionComparator.marketing(version),
                appPath: app?.url,
                bundleIdentifier: app?.bundleIdentifier,
                installedAt: receipt?.time.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        }
    }

    /// Formulae in the Cellar whose name isn't in `known`.
    func formulae(excluding known: Set<String>) -> [InstalledPackage] {
        let fm = FileManager.default
        let cellar = prefix.appending(path: "Cellar").path
        return fm.subdirectoryNames(atPath: cellar).sorted().compactMap { name -> InstalledPackage? in
            guard !known.contains(name) else { return nil }
            let dir = (cellar as NSString).appendingPathComponent(name)
            guard let version = Self.newest(fm.subdirectoryNames(atPath: dir)) else { return nil }
            let receiptPath = ((dir as NSString).appendingPathComponent(version) as NSString)
                .appendingPathComponent("INSTALL_RECEIPT.json")
            let receipt = (try? Data(contentsOf: URL(fileURLWithPath: receiptPath)))
                .flatMap { try? JSONDecoder.brew.decode(FormulaReceipt.self, from: $0) }
            let tap = receipt?.source?.tap
            let canonical = HomebrewTokens.formula(name: name, fullName: tap.map { "\($0)/\(name)" }, tap: tap)
            return InstalledPackage(
                appID: .formula(canonical),
                sourceID: .homebrew,
                token: canonical,
                kind: .formula,
                installedVersion: version,
                installedAt: receipt?.time.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                isDependency: !(receipt?.installedOnRequest ?? true)
            )
        }
    }

    private static func newest(_ versions: [String]) -> String? {
        versions.max { VersionComparator.compare($0, $1) == .orderedAscending }
    }
}
