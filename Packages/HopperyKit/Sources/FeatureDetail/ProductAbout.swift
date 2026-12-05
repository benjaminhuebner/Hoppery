//
//  ProductAbout.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - About

/// Editor's note (when present) and the description, 6 lines with "More". A description from the app's GitHub README
/// keeps its section titles, bullets and links.
struct ProductAbout: View {
    enum Description: Equatable {
        case plain(String)
        /// The README's Markdown (`AppEnrichment.readmeDescription`).
        case markdown(String)
    }

    let editorsNote: String?
    let description: Description?

    var body: some View {
        if editorsNote != nil || description != nil {
            PageSection(String(localized: "About", bundle: #bundle)) {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    if let editorsNote {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Editor’s Note", bundle: #bundle).groupLabel()
                            Text(editorsNote)
                                .bodyText()
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: ProductLayout.textWidth, alignment: .leading)
                        }
                    }
                    switch description {
                    case .plain(let text)?:
                        ExpandableText(text)
                    case .markdown(let markdown)?:
                        ExpandableText(ReadmeText.attributed(markdown), collapsedLineLimit: 8)
                            // Links take the page's link color, not the system blue.
                            .tint(.brewGoldText)
                    case nil:
                        EmptyView()
                    }
                }
            }
        }
    }
}

// MARK: - What's New

/// Release notes that belong to a known version: a GitHub release whose tag is the pending update's or the catalog
/// version (other releases are in the version history). "Version History" opens every release in a sheet.
struct ProductWhatsNew: View {
    struct Content: Equatable {
        var version: String
        var date: Date?
        var notes: String
        var isPendingUpdate: Bool
    }

    let content: Content
    let history: VersionHistory?

    @State private var showsHistory = false

    var body: some View {
        PageSection(String(localized: "What’s New", bundle: #bundle)) {
            if history != nil {
                SeeAllLink(String(localized: "Version History", bundle: #bundle)) { showsHistory = true }
            }
        } content: {
            // The title and "Version History" span the column like every section's; the entry (its date too) keeps
            // the text column's width.
            ReleaseEntry(
                version: content.version,
                date: content.date,
                notes: content.notes,
                note: content.isPendingUpdate ? String(localized: "Update available", bundle: #bundle) : nil
            )
            .frame(maxWidth: ProductLayout.textWidth, alignment: .leading)
        }
        .sheet(isPresented: $showsHistory) {
            if let history { VersionHistorySheet(history: history) }
        }
    }
}

// MARK: - Setup Notes

/// What Homebrew says to do after installing (its caveats), as "Setup Notes": monospaced on the fill stage, the
/// first 6 lines with More / Less like About. "From Homebrew" under the title only in expert mode.
struct ProductCaveats: View {
    let caveats: String
    let expertMode: Bool

    var body: some View {
        PageSection(String(localized: "Setup Notes", bundle: #bundle),
                    subtitle: expertMode ? String(localized: "From Homebrew", bundle: #bundle) : nil) {
            ExpandableText(AttributedString(caveats), font: Theme.Typography.code, isBoxed: true)
        }
    }
}

// MARK: - Previews

#Preview("About and What's New") {
    let history = VersionHistory(appName: "Stats", releases: [
        AppRelease(tag: "v3.0.26", date: .now.addingTimeInterval(-6 * 86_400),
                   notes: "## Changes\n- Fixed the GPU module on M4\n- **New:** fan control\n- Faster startup"),
        AppRelease(tag: "v3.0.25", date: .now.addingTimeInterval(-30 * 86_400), notes: "- Smaller fixes"),
    ], releasesPage: URL(string: "https://github.com/exelban/stats/releases"))
    BrewPreviewPair(alignment: .topLeading) {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupGap) {
            ProductAbout(
                editorsNote: "A menu bar monitor that stays out of the way until you need it.",
                description: .markdown("Stats shows CPU, GPU, memory, disk, network, battery and sensors in the menu bar.\n\n**Features**\n• Every module can be turned on or off\n• [Fan control](https://github.com/exelban/stats) on Intel Macs")
            )
            ProductWhatsNew(content: .init(
                version: "3.0.26", date: .now.addingTimeInterval(-6 * 86_400),
                notes: "## Changes\n- Fixed the GPU module on M4\n- **New:** fan control\n- Faster startup",
                isPendingUpdate: false
            ), history: history)
            // Notes that are only a link.
            ProductWhatsNew(content: .init(
                version: "1.9.14", date: .now.addingTimeInterval(-2 * 86_400),
                notes: "https://obsidian.md/changelog/2025-09-22-desktop-v1.9.14/",
                isPendingUpdate: false
            ), history: nil)
        }
    }
    .frame(width: 1400, height: 760)
}

#Preview("Caveats") {
    BrewPreviewPair(alignment: .topLeading) {
        ProductCaveats(caveats: "To use the command line tool, add it to your PATH:\n  export PATH=\"/opt/homebrew/bin:$PATH\"",
                       expertMode: true)
    }
    .frame(width: 1400, height: 260)
}
