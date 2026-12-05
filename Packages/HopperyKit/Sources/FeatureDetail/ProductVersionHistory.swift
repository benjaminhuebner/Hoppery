//
//  ProductVersionHistory.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The app's published GitHub releases, newest first, for the version history.
struct VersionHistory: Equatable {
    var appName: String
    var releases: [AppRelease]
    /// The releases on GitHub, linked at the bottom of the sheet.
    var releasesPage: URL?
}

// MARK: - Entry

/// One release: "Version 3.0.26", its date on the right, then the notes cut to a few lines with "More".
struct ReleaseEntry: View {
    let version: String
    let date: Date?
    let notes: String?
    /// A word after the version ("Update available").
    var note: String?

    private static let collapsedLineLimit = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text("Version \(Formatters.version(version))", bundle: #bundle)
                    .rowTitle()
                    .textSelection(.enabled)
                if let note {
                    Text(note)
                        .secondaryText()
                }
                Spacer(minLength: Theme.Spacing.m)
                if let date {
                    Text(Formatters.relativeDate(date))
                        .secondaryText()
                }
            }
            if let notes = notes?.nonBlank {
                ReleaseNotesText(notes: notes, collapsedLineLimit: Self.collapsedLineLimit)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Release notes cut to `collapsedLineLimit` lines with "More". Notes that are only a link show as a "Release Notes"
/// link, not as the bare address.
private struct ReleaseNotesText: View {
    let notes: String
    let collapsedLineLimit: Int

    @Environment(\.openURL) private var openURL

    var body: some View {
        if let link = ReleaseNotes.onlyLink(notes) {
            Button(localized("Release Notes")) { openURL(link) }
                .buttonStyle(.brewText)
                .help(link.absoluteString)
                .accessibilityHint(localized("Opens \(link.displayHost) in your browser"))
        } else {
            ExpandableText(ReleaseNotes.attributed(notes), collapsedLineLimit: collapsedLineLimit)
                // Links in the notes take the page's link color, not the system blue.
                .tint(.brewGoldText)
        }
    }
}

// MARK: - Section

/// The version history as a section of its own, for an app whose latest release isn't the version Homebrew
/// installs (so there's no What's New): the newest release, and "See All" for the rest.
struct ProductVersionHistorySection: View {
    let history: VersionHistory

    @State private var showsHistory = false

    var body: some View {
        if let newest = history.releases.first {
            PageSection(String(localized: "Version History", bundle: #bundle)) {
                if history.releases.count > 1 {
                    SeeAllLink(String(localized: "See All", bundle: #bundle)) { showsHistory = true }
                }
            } content: {
                // The title and "See All" span the column; the entry keeps the text column's width.
                ReleaseEntry(version: newest.version, date: newest.date, notes: newest.notes)
                    .frame(maxWidth: ProductLayout.textWidth, alignment: .leading)
            }
            .sheet(isPresented: $showsHistory) {
                VersionHistorySheet(history: history)
            }
        }
    }
}

// MARK: - Sheet

/// Every release in one scrolling list: the version with its date under it in a leading column, the notes beside it
/// (6 lines, "More" for long ones), a hairline between releases. "Releases on GitHub" at the bottom; Done is the
/// default button (Return), and Esc closes too.
struct VersionHistorySheet: View {
    let history: VersionHistory

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Version History", bundle: #bundle)
                    .panelTitle()
                Text(history.appName)
                    .secondaryText()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.top, Theme.Spacing.l)
            .padding(.bottom, Theme.Spacing.m)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(history.releases.enumerated()), id: \.element.id) { index, release in
                        if index > 0 {
                            Divider()
                        }
                        HistoryRow(release: release)
                            .padding(.vertical, Theme.Spacing.l)
                    }
                }
                .padding(.horizontal, Theme.Spacing.xl)
            }

            Divider()

            HStack {
                if let page = history.releasesPage, page.isWebURL {
                    Button(localized("Releases on GitHub")) { openURL(page) }
                        .buttonStyle(.brewText)
                        .help(page.absoluteString)
                        .accessibilityHint(localized("Opens github.com in your browser"))
                }
                Spacer()
                Button(localized("Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.m)
        }
        .frame(minWidth: 600, idealWidth: 640, minHeight: 480, idealHeight: 640)
        .background(.brewSurfaceRaised)
        .background {
            Button(localized("Close"), action: { dismiss() })
                .keyboardShortcut(.cancelAction)
                .hidden()
        }
    }
}

/// One release in the sheet: version and date in the leading column, the notes beside.
private struct HistoryRow: View {
    let release: AppRelease

    private static let leadingWidth: CGFloat = 120

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.l) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(Formatters.version(release.version))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.brewTextPrimary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                if let date = release.date {
                    Text(Formatters.date(date))
                        .secondaryText()
                }
            }
            .frame(width: Self.leadingWidth, alignment: .leading)

            notes
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var notes: some View {
        if let notes = release.notes?.nonBlank {
            ReleaseNotesText(notes: notes, collapsedLineLimit: 6)
        }
    }
}

#Preview("Version history") {
    VersionHistorySheet(history: VersionHistory(appName: "Stats", releases: [
        AppRelease(tag: "v3.0.26", date: .now.addingTimeInterval(-6 * 86_400),
                   notes: "## Changes\n- Fixed the GPU module on M4\n- **New:** fan control\n- Faster startup\n- Lower memory use\n- The network module shows both directions\n- Fixed the battery module on Intel Macs"),
        AppRelease(tag: "v3.0.25", date: .now.addingTimeInterval(-30 * 86_400), notes: "- Smaller fixes"),
        AppRelease(tag: "v3.0.24", date: .now.addingTimeInterval(-60 * 86_400),
                   notes: "https://example.com/changelog/3.0.24"),
    ], releasesPage: URL(string: "https://github.com/exelban/stats/releases")))
    .environment(HopperyModel.preview())
}
