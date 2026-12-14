//
//  HomebrewPackage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.07.26.
//

import BrewCore
import Foundation

/// A normalized entry from the Homebrew JSON API (cask or formula). zerobrew reads the same formula index.
struct HomebrewPackage: Hashable, Codable, Sendable, Identifiable {
    var token: String
    var kind: PackageKind
    /// The cask's `name` list; a formula's own name.
    var names: [String]
    var desc: String?
    var homepage: URL?
    var version: String?
    var autoUpdates: Bool
    var isDeprecated: Bool
    var isDisabled: Bool
    /// Homebrew's reason for `isDeprecated` or `isDisabled`.
    var deprecationReason: String?
    var retirement: Retirement? {
        isDeprecated || isDisabled ? Retirement(reason: deprecationReason, isDisabled: isDisabled) : nil
    }
    var caveats: String?
    /// App bundle names as installed, e.g. ["Firefox.app"].
    var appArtifacts: [String]
    /// Best-effort guesses from the uninstall and zap stanzas, most likely first.
    var bundleIdentifiers: [String]
    /// E.g. "13" from `depends_on.macos`.
    var minimumMacOS: String?
    var license: String?
    var dependencies: [String]
    var downloadURL: URL?
    var hasZap: Bool
    /// Cask artifact types present, e.g. ["app", "zap", "uninstall"], ["binary"], ["pkg"].
    var artifactKinds: [String]
    /// The cask's download has no checksum (`sha256 :no_check`).
    var skipsChecksum: Bool
    /// `trash` paths of the zap stanza, with `~` unexpanded. `rmdir` entries are left out: they name shared folders.
    var zapPaths: [String]
    /// Bundle IDs from `uninstall.quit`.
    var quitBundleIdentifiers: [String]

    var id: AppID { AppID(kind: kind, token: token) }

    /// A cask that ships an .app or another user-facing bundle. Installer-package casks count unless they ship
    /// command line binaries or are SDKs and runtimes (`dotnet-sdk`, `temurin`), which are command line tools.
    var isGUIApp: Bool {
        guard kind == .cask, !isFont else { return false }
        let userFacing: Set<String> = ["app", "prefpane", "qlplugin", "screen_saver", "dictionary", "colorpicker", "input_method"]
        if artifactKinds.contains(where: userFacing.contains) { return true }
        if artifactKinds.contains("binary") { return false }
        if Self.looksLikeDeveloperRuntime(token) { return false }
        return artifactKinds.contains { ["suite", "pkg", "installer"].contains($0) }
    }

    /// Formulae, and casks that aren't GUI apps (binary-only casks such as `codex`, SDKs and runtimes).
    var isCommandLine: Bool {
        if kind == .formula { return true }
        return kind == .cask && !isFont && !isGUIApp
    }

    private static func looksLikeDeveloperRuntime(_ token: String) -> Bool {
        let markers = ["sdk", "jdk", "temurin", "corretto", "zulu", "graalvm", "-cli", "runtime", "credential-manager", "toolchain"]
        return markers.contains { token.contains($0) }
    }

    var isFont: Bool { kind == .cask && token.hasPrefix("font-") }

    /// zerobrew can install this cask: nothing but command line binaries, with a checksum. zerobrew (0.4) installs
    /// only a cask's `binary` artifacts and refuses downloads without a checksum.
    var isZerobrewInstallable: Bool {
        kind == .cask && !skipsChecksum && artifactKinds.contains("binary")
            && artifactKinds.allSatisfy { $0 == "binary" || $0 == "zap" }
    }

    init(
        token: String, kind: PackageKind, names: [String] = [], desc: String? = nil, homepage: URL? = nil,
        version: String? = nil, autoUpdates: Bool = false, isDeprecated: Bool = false,
        isDisabled: Bool = false, deprecationReason: String? = nil, caveats: String? = nil, appArtifacts: [String] = [], bundleIdentifiers: [String] = [],
        minimumMacOS: String? = nil, license: String? = nil, dependencies: [String] = [], downloadURL: URL? = nil,
        hasZap: Bool = false, artifactKinds: [String] = [], skipsChecksum: Bool = false, zapPaths: [String] = [],
        quitBundleIdentifiers: [String] = []
    ) {
        self.token = token; self.kind = kind; self.names = names; self.desc = desc; self.homepage = homepage
        self.version = version; self.autoUpdates = autoUpdates; self.isDeprecated = isDeprecated
        self.isDisabled = isDisabled; self.deprecationReason = deprecationReason; self.caveats = caveats; self.appArtifacts = appArtifacts
        self.bundleIdentifiers = bundleIdentifiers; self.minimumMacOS = minimumMacOS; self.license = license
        self.dependencies = dependencies; self.downloadURL = downloadURL; self.hasZap = hasZap
        self.artifactKinds = artifactKinds; self.skipsChecksum = skipsChecksum; self.zapPaths = zapPaths
        self.quitBundleIdentifiers = quitBundleIdentifiers
    }
}
