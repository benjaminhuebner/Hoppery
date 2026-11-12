//
//  OtherMacsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// The apps the other Macs' lists in iCloud (`MacAppList`) have and this Mac doesn't, one group per Mac, each with
/// "Install All…" (`AppListImportSheet`) and "Remove from iCloud…". The sidebar shows the page only while such a list
/// exists (`HopperyModel.showsOtherMacs`).
public struct OtherMacsView: View {
    @State private var macToRemove: MacAppList?

    public init() {}

    public var body: some View {
        List {
            PageHeader(title: "On Other Macs", subtitle: "Apps your other Macs have that this one doesn’t.")
                .modifier(PageRow(top: Theme.Spacing.pageTop - ListPage.styleVertical,
                                  bottom: Theme.Spacing.headerGap))

            OtherMacsRows { macToRemove = $0 }

            Color.clear
                .frame(height: Theme.Spacing.pageBottom - ListPage.styleVertical)
                .modifier(PageRow(top: 0, bottom: 0))
                .accessibilityHidden(true)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .safeAreaPadding(.horizontal, ListPage.scrollPadding)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollingToolbarTitle("On Other Macs")
        .libraryPageTitle("On Other Macs")
        .acceptsAppListDrop()
        .cloudListRemovalAlert(for: $macToRemove)
    }
}

/// One group per Mac. The page can still show for a moment after the last list was removed, so it has an empty
/// state.
private struct OtherMacsRows: View {
    /// Asks whether the Mac's list should leave iCloud.
    let remove: (MacAppList) -> Void

    @EnvironmentModel private var model
    @Environment(AppListTransfer.self) private var transfer: AppListTransfer?

    var body: some View {
        if model.otherMacLists.isEmpty {
            EmptyStateView(
                "No Other Macs",
                systemImage: "laptopcomputer.and.iphone",
                message: "Apps from your other Macs appear here once Hoppery runs on them with your Apple ID."
            )
            .frame(maxWidth: .infinity, minHeight: 420)
            .modifier(PageRow(top: 0, bottom: 0))
        } else {
            ForEach(Array(model.otherMacLists.enumerated()), id: \.element.id) { index, mac in
                MacSection(mac: mac, isFirst: index == 0) {
                    transfer?.opened = AppListTransfer.OpenedList(cloudMac: mac)
                } onRemove: {
                    remove(mac)
                }
            }
        }
    }
}

private struct MacSection: View {
    let mac: MacAppList
    let isFirst: Bool
    let onInstallAll: () -> Void
    let onRemove: () -> Void

    @EnvironmentModel private var model

    var body: some View {
        let ready = model.isReadyForAppList
        let items = model.appListPlan(mac.appList).filter(\.status.isSelectable)
        Section {
            LibrarySectionHeader(
                mac.name,
                // No count beside the name: it would read as how many apps that Mac has.
                subtitle: Self.summary(missing: ready ? items.count : nil, updated: mac.updatedAt),
                icon: {
                    // As large as the app icons under it, so the name starts where theirs do.
                    MacDeviceIconView(name: mac.name, size: Theme.IconSize.row)
                        .frame(width: Theme.IconSize.row)
                }
            ) {
                HStack(spacing: Theme.Spacing.l) {
                    Button("Remove from iCloud…", action: onRemove)
                        .buttonStyle(.brewText(.secondary))
                        .help("Remove this Mac’s list from iCloud, for example after you sold it")
                    if !items.isEmpty {
                        Button("Install All…", action: onInstallAll)
                            .pillButton(.neutral)
                    }
                }
            }
            .contextMenu {
                if !items.isEmpty {
                    Button("Install All…", action: onInstallAll)
                    Divider()
                }
                Button("Remove from iCloud…", action: onRemove)
            }
            .modifier(PageRow(top: isFirst ? 0 : Theme.Spacing.groupGap, bottom: Theme.Spacing.groupHeaderGap))

            if items.isEmpty {
                Text(ready ? "All of its apps are on this Mac." : "Checking what’s on this Mac…")
                    .secondaryText()
                    .modifier(PageRow(top: Theme.Spacing.xs, bottom: 0, leading: LibraryRowMetrics.textInset))
            } else {
                ForEach(items) { item in
                    Group {
                        if let app = model.app(item.appID) {
                            InstalledListRow(app: app, link: app.id) {
                                Text(app.displaySubtitle ?? model.preferences.noun(for: app.listedKind).title)
                            } trailing: {
                                GetButton(app: app)
                            }
                            .appContextMenu(app)
                        } else {
                            TapAppRow(item: item)
                        }
                    }
                    .modifier(AppRowStyle(isLast: item.id == items.last?.id))
                    .selectionDisabled()
                }
            }
        }
    }

    /// "4 apps not on this Mac · updated 2 hours ago", or only when it was updated while the count is unknown or 0.
    private static func summary(missing: Int?, updated: Date) -> String {
        let when = Formatters.relativeDateInSentence(updated)
        guard let missing, missing > 0 else { return "Updated \(when)" }
        return "\(LibraryFormat.count(missing, "app", "apps")) not on this Mac · updated \(when)"
    }
}

/// An app from a tap that isn't on this Mac yet: the catalog doesn't know it, so it has no page and no Get button.
private struct TapAppRow: View {
    let item: AppListPlanItem

    @EnvironmentModel private var model

    var body: some View {
        InstalledListRow(name: item.name) {
            AppIconView(request: ArtworkRequest(appID: item.appID, name: item.name, hasCaskFlowIcon: false),
                        isCommandLine: item.isCommandLine, size: Theme.IconSize.row)
        } detail: {
            if case .needsTap(let tap) = item.status {
                Text(model.preferences.expertMode ? "From \(tap)" : "From a developer’s source")
            }
        } trailing: {
            EmptyView()
        }
        .accessibilityElement(children: .combine)
    }
}
