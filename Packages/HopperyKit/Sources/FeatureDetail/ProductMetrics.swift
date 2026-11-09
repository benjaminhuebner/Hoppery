//
//  ProductMetrics.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The facts row under the header: Downloads (this month), Version and Size for everyone; Requires only when the app
/// needs a newer macOS than this Mac has; Chart, License, Requires and Kind in expert mode (`MetricTile`).
///
/// Only facts with a value are shown, sharing the width equally. Every fact reserves its caption line, so captions
/// arriving later never move the row. Size alone may hold its place ("—") while the enrichment, then the download
/// size, may still bring it (`reservesSize`).
struct ProductMetrics: View {
    let app: CatalogApp
    let chartRank: Int?
    /// The Mac App Store listing's size, else the size of the download (reported by the server it comes from). Nil
    /// while unknown; shown as "—" only while `reservesSize`.
    let sizeBytes: Int64?
    /// The size may still arrive: keep its tile.
    let reservesSize: Bool
    /// Release date of the catalog version, when known (version-matched GitHub release).
    let releaseDate: Date?

    @EnvironmentModel private var model

    private struct Fact: Identifiable {
        let label: String
        let value: String
        var caption: String?
        var id: String { label }
    }

    var body: some View {
        let facts = facts
        // One row between two hairlines, the facts divided by thin lines: each fact once, and only here.
        if !facts.isEmpty {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 0) {
                    ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                        if index > 0 {
                            Divider().frame(height: 34)
                        }
                        MetricTile(label: fact.label, value: fact.value, caption: fact.caption)
                    }
                }
                .padding(.vertical, Theme.Spacing.l)
                Divider()
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Downloads, version, size and the macOS it needs for everyone; the chart rank, license and package kind only in
    /// expert mode.
    private var facts: [Fact] {
        var facts: [Fact] = []
        let expert = model.preferences.expertMode
        if let installs = app.installs30d, installs > 0 {
            facts.append(Fact(label: "Downloads", value: Formatters.compactCount(installs), caption: "This month"))
        }
        if expert, let chartRank {
            facts.append(Fact(label: "Chart", value: "#\(chartRank)", caption: ChartKind.top(app.listedKind).title(expert: true)))
        }
        if let version = versionValue {
            facts.append(Fact(label: "Version", value: version, caption: versionCaption))
        }
        if let sizeBytes {
            facts.append(Fact(label: "Size", value: Formatters.byteSize(sizeBytes)))
        } else if reservesSize {
            facts.append(Fact(label: "Size", value: "—"))
        }
        // What macOS it needs: for everyone only when this Mac is too old (Hoppery itself needs macOS 26, so
        // "macOS 12 or later" would always be true); expert mode always.
        if let requires = MacOSRequirement.version(for: app.minimumSystemVersion) {
            let isUnmet = MacOSRequirement.isUnmet(requires)
            if isUnmet || expert {
                facts.append(Fact(label: "Requires", value: "macOS \(requires)",
                                  caption: isUnmet ? "Newer than this Mac" : "or later"))
            }
        }
        if expert, let license = app.license?.trimmingCharacters(in: .whitespaces), !license.isEmpty {
            facts.append(Fact(label: "License", value: Self.shortLicense(license),
                              caption: app.isOpenSource == true ? "Open source" : nil))
        }
        if expert, let kind {
            facts.append(Fact(label: "Kind", value: kind.value, caption: kind.caption))
        }
        return facts
    }

    /// "MIT", "GPL-3.0+" (from "GPL-3.0-or-later"), "LGPL-2.1" (from "LGPL-2.1-only"); a long license name
    /// ("MIT or Apache-2.0", "Custom") keeps its first part.
    static func shortLicense(_ license: String) -> String {
        let first = license.components(separatedBy: CharacterSet(charactersIn: ",;/")).first ?? license
        let trimmed = first
            .replacingOccurrences(of: "-or-later", with: "+")
            .replacingOccurrences(of: " or later", with: "+")
            .replacingOccurrences(of: "-only", with: "")
            .trimmingCharacters(in: .whitespaces)
        return trimmed.count > 14 ? String(trimmed.prefix(13)) + "…" : trimmed
    }

    /// Whether `shortLicense` left part of the license out (a second license, or the end of a long name), so the
    /// Details column spells it out; "GPL-3.0+" for "GPL-3.0-or-later" leaves nothing out.
    static func shortLicenseLeavesOut(_ license: String) -> Bool {
        let parts = license.components(separatedBy: CharacterSet(charactersIn: ",;/"))
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return parts.count > 1 || shortLicense(license).hasSuffix("…")
    }

    /// Nil when no version is known (then there is no Version fact).
    private var versionValue: String? {
        guard let version = app.version ?? model.installedPackage(for: app.id)?.installedVersion,
              !version.isEmpty else { return nil }
        return Formatters.version(version)
    }

    /// "You have 3.6.4" only when an update is really pending. An app that updates itself says so only while
    /// Settings → Updates leaves such apps alone, instead of showing a version Homebrew recorded long ago. The same
    /// rule as the Installed list's.
    private var versionCaption: String? {
        if let package = model.installedPackage(for: app.id), let update = model.updates[app.id],
           let installed = update.installedVersion ?? package.installedVersion {
            return "You have \(Formatters.version(installed))"
        }
        if app.autoUpdates, !model.preferences.includeSelfUpdatingApps { return "Updates itself" }
        if model.installedPackage(for: app.id) != nil { return "Installed" }
        if let releaseDate { return Formatters.relativeDate(releaseDate) }
        return nil
    }

    /// What gets installed, in Homebrew's word, with what that is under it: "Cask · Mac app", "Cask · Command line"
    /// (a cask without an app), "Formula · Command line". Expert mode only (`facts`): outside it everything in the
    /// store is a Mac app. Where it comes from is in Details, with the other sources.
    private var kind: (value: String, caption: String)? {
        let packageKind = model.installedPackage(for: app.id)?.kind
            ?? (model.effectiveOffer(for: app) ?? app.preferredOffer)?.kind
        guard let packageKind else { return nil }
        return (packageKind.noun(expert: true).title, app.isCommandLine ? "Command line" : "Mac app")
    }
}

#Preview("Metrics") {
    let model = HopperyModel.preview()
    return BrewPreviewPair(alignment: .topLeading) {
        VStack(spacing: Theme.Spacing.l) {
            ProductMetrics(app: SampleData.app("iterm2"), chartRank: 7, sizeBytes: nil, reservesSize: true, releaseDate: nil)
            // Size unknown once the enrichment arrived: no "Size —".
            ProductMetrics(app: SampleData.app("iterm2"), chartRank: nil, sizeBytes: nil, reservesSize: false, releaseDate: nil)
            ProductMetrics(app: SampleData.app("ghostty"), chartRank: 3, sizeBytes: 48_000_000, reservesSize: false,
                           releaseDate: .now.addingTimeInterval(-6 * 86_400))
        }
    }
    .frame(width: 1500, height: 260)
    .environment(model)
}
