//
//  AvailableUpdates.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The available updates grouped by kind, placeholder rows while they load, or an empty state that says why nothing
/// is listed.
struct AvailableUpdates: View {
    let items: [UpdateItem]
    /// Package manager rows stand above; with nothing else to say, they are the page's content.
    let hasManagerRows: Bool
    /// The side expert mode's switch shows (`LibraryKindSwitch`), without group headers; nil shows both, each headed.
    var shownKind: PackageKind? = nil

    @EnvironmentModel private var model

    /// No package manager on this Mac and nothing installed: the page offers to install Homebrew.
    static func showsNoHomebrew(model: HopperyModel, items: [UpdateItem]) -> Bool {
        let hasManager = [SourceKind.zerobrew, .homebrew].contains { model.managerStatus[$0]?.isInstalled == true }
        let managersKnown = [SourceKind.zerobrew, .homebrew].allSatisfy { model.managerStatus[$0] != .unknown }
        return items.isEmpty && model.hasLoadedInstalled && !hasManager && managersKnown && model.installed.isEmpty
    }

    var body: some View {
        if !model.hasLoadedInstalled || (items.isEmpty && model.isCheckingForUpdates && model.preferences.lastUpdateCheck == nil) {
            UpdateRowsSkeleton()
        } else if items.isEmpty {
            if !(hasManagerRows && model.activeBlocker == nil && model.lastUpdateCheckFailure == nil) {
                emptyState
                    .frame(maxWidth: .infinity, minHeight: 360)
                    .transition(.opacity)
            }
        } else {
            // The source is named only when it tells rows apart.
            let showsSource = Set(items.map(\.update.sourceID)).count > 1
            let byKind = Dictionary(grouping: items, by: \.app.listedKind)
            let kinds = PackageKind.allCases.filter { byKind[$0] != nil }
            // The rows go straight into the page's lazy stack: a nested lazy stack is laid out again for every row.
            ForEach(kinds, id: \.self) { kind in
                let updates = byKind[kind] ?? []
                if shownKind == nil {
                    LibrarySectionHeader(model.preferences.noun(for: kind).pluralTitle, count: updates.count)
                        .padding(.top, kind == kinds.first ? 0 : Theme.Spacing.groupGap)
                        .padding(.bottom, Theme.Spacing.groupHeaderGap)
                }
                ForEach(updates) { item in
                    UpdateRow(update: item.update, app: item.app, showsSource: showsSource,
                              showsSeparator: item.id != updates.last?.id)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if Self.showsNoHomebrew(model: model, items: items) {
            EmptyStateView(
                String(localized: "Homebrew Isn’t Installed", bundle: #bundle),
                systemImage: "shippingbox",
                message: String(localized: "Hoppery installs and updates apps with Homebrew.", bundle: #bundle)
            ) {
                Button(localized("Install Homebrew")) { model.installManager(.homebrew) }
                    .pillButton(.primary, size: .large)
                    .disabled(model.latestManagerOperation(for: .homebrew).map { !$0.isFinished } ?? false)
            }
        } else if let blocked = model.activeBlocker {
            // "Everything Is Up to Date" would be a guess: the blocked manager wasn't asked.
            EmptyStateView(
                String(localized: "Waiting for Xcode’s License", bundle: #bundle),
                systemImage: "doc.text",
                message: String(localized: "Accept it to check your apps for updates.", bundle: #bundle)
            ) {
                Button(localized("Review…")) { model.requestBlockerResolution(blocked.manager) }
                    .pillButton(.neutral, size: .large)
            }
        } else if let failure = model.lastUpdateCheckFailure {
            EmptyStateView(
                String(localized: "Couldn’t Check for Updates", bundle: #bundle),
                systemImage: "exclamationmark.triangle",
                // The backend's words only in expert mode; otherwise in the tooltip.
                message: model.preferences.expertMode
                    ? failure
                    : String(localized: "Check your internet connection, then try again.", bundle: #bundle)
            ) {
                Button(localized("Try Again")) { Task { await model.checkForUpdates() } }
                    .pillButton(.neutral, size: .large)
                    .disabled(model.isCheckingForUpdates)
            }
            .lineLimit(3)
            .help(failure)
        } else {
            let noun = (shownKind ?? .cask).noun(expert: shownKind != nil).plural
            EmptyStateView(
                String(localized: "Everything Is Up to Date", bundle: #bundle),
                systemImage: "checkmark.circle",
                message: String(localized: "Updates for your \(noun) appear here.", bundle: #bundle)
            )
        }
    }
}

/// Sizes shared by the update rows and their loading placeholder.
enum UpdateRowMetrics {
    static let iconSize = Theme.IconSize.listCard
    static let iconSpacing = Theme.Spacing.m
    static let rowPadding: CGFloat = 12
    /// Separators start under the app name, like the charts.
    static var separatorInset: CGFloat { iconSize + iconSpacing }
}

private struct UpdateRowsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<6, id: \.self) { index in
                HStack(spacing: UpdateRowMetrics.iconSpacing) {
                    SkeletonShape(width: UpdateRowMetrics.iconSize * 0.8, height: UpdateRowMetrics.iconSize * 0.8,
                                  radius: Theme.Radius.icon(for: UpdateRowMetrics.iconSize * 0.8))
                        .frame(width: UpdateRowMetrics.iconSize, height: UpdateRowMetrics.iconSize)
                    VStack(alignment: .leading, spacing: 7) {
                        SkeletonShape(width: 140 - CGFloat(index % 3) * 22, height: 11)
                        SkeletonShape(width: 96, height: 9)
                    }
                    Spacer(minLength: 0)
                    SkeletonShape.pill()
                }
                .padding(.vertical, UpdateRowMetrics.rowPadding)
                if index < 5 {
                    Divider()
                        .padding(.leading, UpdateRowMetrics.separatorInset)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("Loading updates"))
    }
}
