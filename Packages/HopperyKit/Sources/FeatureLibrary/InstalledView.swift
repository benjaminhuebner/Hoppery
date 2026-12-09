//
//  InstalledView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// What Homebrew and zerobrew installed on this Mac, as one selectable list grouped by kind; in expert mode one side
/// at a time (`LibraryKindSwitch`). An app Homebrew still lists but whose bundle is gone (`isAppMissing`) isn't
/// shown. The rows select like any Mac list; right-click offers `InstalledActions`.
public struct InstalledView: View {
    @EnvironmentModel private var model
    @Environment(\.showAppDetails) private var showDetails

    /// The filter field's text.
    @State private var query = ""
    @State private var selection: Set<AppID> = []
    @State private var uninstallRequest: UninstallRequest?
    /// The placeholder rows fade in only when the first load takes longer than 300 ms.
    @State private var showsPlaceholders = false
    @AppStorage(LibraryKindSwitch.installedKey) private var shownKind: PackageKind = .cask

    /// Below this a cleanup line would only add noise.
    private static let cleanupThreshold: Int64 = 50_000_000

    public init() {}

    public var body: some View {
        let all = makeRows()
        let switchesKind = model.preferences.expertMode && model.hasLoadedInstalled && !all.isEmpty
        let side = switchesKind ? all.filter { $0.app.listedKind == shownKind } : all
        let rows = matching(side)
        // Follows the whole list, not the filtered rows, so lines don't change while typing.
        let showsSource = model.preferences.expertMode || Set(all.map(\.sourceKey)).count > 1
        let groups = InstalledGroups(rows: rows, preferences: model.preferences)
        let showsFilter = model.hasLoadedInstalled && (all.count > 8 || !query.isEmpty)

        // What ⌘C, Delete and ⌘⌫ act on: not apps hidden by the filter.
        let visibleSelection = selection.intersection(rows.map(\.id))

        List(selection: $selection) {
            // The page margins are rows, not content margins: a Mac `List` ignores `contentMargins` (`ListPage`).
            header(showsFilter: showsFilter)
                .modifier(PageRow(top: Theme.Spacing.pageTop - ListPage.styleVertical,
                                  bottom: Theme.Spacing.headerGap))

            if switchesKind {
                LibraryKindSwitch(kind: $shownKind,
                                  counts: Dictionary(grouping: all, by: \.app.listedKind).mapValues(\.count))
                    .modifier(PageRow(top: 0, bottom: Theme.Spacing.headerGap))
            }

            thisMac(all: all, side: switchesKind ? shownKind : nil, rows: rows, groups: groups,
                    showsSource: showsSource)

            Color.clear
                .frame(height: Theme.Spacing.pageBottom - ListPage.styleVertical)
                .modifier(PageRow(top: 0, bottom: 0))
                .accessibilityHidden(true)
        }
        // The inset style's selection is rounded and inside the page; the plain style's spans the whole width.
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .safeAreaPadding(.horizontal, ListPage.scrollPadding)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollingToolbarTitle(String(localized: "Installed", bundle: #bundle))
        .libraryPageTitle(String(localized: "Installed", bundle: #bundle))
        .onCopyCommand {
            let names = visibleSelection.compactMap { model.app($0)?.name }.sorted()
            return names.isEmpty ? [] : [NSItemProvider(object: names.joined(separator: "\n") as NSString)]
        }
        .contextMenu(forSelectionType: AppID.self) { ids in
            if !ids.isEmpty {
                InstalledActions(ids: ids, uninstall: requestUninstall)
            }
        } primaryAction: { ids in
            // Double-click or Return.
            if ids.count == 1, let id = ids.first { showDetails(id) }
        }
        .onDeleteCommand {
            requestUninstall(Array(visibleSelection))
        }
        .onKeyPress(.delete, phases: .down) { press in
            // ⌘⌫, like Finder's Move to Trash.
            guard press.modifiers.contains(.command), !visibleSelection.isEmpty else { return .ignored }
            requestUninstall(Array(visibleSelection))
            return .handled
        }
        .onChange(of: rows.map(\.id)) { _, ids in
            // Rows that were uninstalled or filtered out leave the selection.
            let shown = Set(ids)
            if !selection.isSubset(of: shown) { selection.formIntersection(shown) }
        }
        .task {
            // Homebrew's dry run takes about a second; once per launch is enough, and a cleanup refreshes it.
            if model.housekeeping.reclaimableBytes == nil { await model.refreshStorageEstimate() }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            withBrewAnimation(Theme.Motion.fade) { showsPlaceholders = true }
        }
        .acceptsAppListDrop()
        .sheet(item: $uninstallRequest) { request in
            UninstallConfirmation(appIDs: request.appIDs)
        }
    }

    // MARK: Header

    private func header(showsFilter: Bool) -> some View {
        let refreshing = model.isRefreshingInstalled && model.hasLoadedInstalled
        return PageHeader(title: String(localized: "Installed", bundle: #bundle)) {
            RefreshingIndicator(isShown: refreshing)
            if showsFilter {
                FilterField(String(localized: "Filter", bundle: #bundle), text: $query)
                    .frame(width: 200)
            }
        }
    }

    // MARK: On This Mac

    /// - Parameter side: the side expert mode's switch shows, whose rows come without a group header.
    @ViewBuilder
    private func thisMac(all: [InstalledRow], side: PackageKind?, rows: [InstalledRow], groups: InstalledGroups,
                         showsSource: Bool) -> some View {
        // A blocked manager's apps are missing from the list: say so instead of showing a shorter list.
        if let blocked = model.activeBlocker {
            BlockerNotice(request: blocked)
                .modifier(PageRow(top: 0, bottom: NoticeCard.spacing))
        }

        if !model.hasLoadedInstalled {
            ForEach(0..<6, id: \.self) { index in
                InstalledPlaceholderRow(index: index)
                    .opacity(showsPlaceholders ? 1 : 0)
                    .modifier(AppRowStyle(isLast: index == 5))
                    .selectionDisabled()
            }
        } else if all.isEmpty {
            // The notice above says why nothing is listed; "No Apps Installed" under it would contradict it.
            if model.activeBlocker == nil {
                EmptyStateView(String(localized: "No Apps Installed", bundle: #bundle),
                               systemImage: "square.and.arrow.down",
                               message: String(localized: "Apps you get in Hoppery appear here.", bundle: #bundle))
                    .modifier(EmptyRow())
            }
        } else if let side, !all.contains(where: { $0.app.listedKind == side }) {
            let empty = Self.emptySide(model.preferences.noun(for: side).variant)
            EmptyStateView(empty.title, systemImage: "square.and.arrow.down", message: empty.message)
                .modifier(EmptyRow())
        } else if rows.isEmpty {
            let filter = query.trimmingCharacters(in: .whitespaces)
            EmptyStateView(String(localized: "No Matches", bundle: #bundle), systemImage: "magnifyingglass",
                           message: String(localized: "No installed app matches “\(filter)”.", bundle: #bundle))
                .modifier(EmptyRow())
        } else {
            let sections = groups.sections
            if side != nil, let section = sections.first {
                // The switch names and counts the side; a `Section` would add the list's group spacing under it.
                appRows(section.rows, showsSource: showsSource)
            } else {
                ForEach(Array(sections.enumerated()), id: \.element.title) { index, section in
                    Section {
                        LibrarySectionHeader(section.title, count: section.rows.count)
                            .modifier(PageRow(top: index == 0 ? 0 : Theme.Spacing.groupGap,
                                              bottom: Theme.Spacing.groupHeaderGap))
                        appRows(section.rows, showsSource: showsSource)
                    }
                }
            }
            if let cleanup = cleanupState {
                InstalledCleanupLine(state: cleanup)
                    .modifier(PageRow(top: Theme.Spacing.xl, bottom: 0, leading: LibraryRowMetrics.textInset))
            }
        }
    }

    private func appRows(_ rows: [InstalledRow], showsSource: Bool) -> some View {
        ForEach(rows) { row in
            InstalledListRow(app: row.app) {
                InstalledDetailLine(row: row, showsSource: showsSource)
            } trailing: {
                InstalledRowActions(row: row, uninstall: requestUninstall)
            }
            .typeSelectEquivalent(Text(verbatim: row.name))
            .modifier(AppRowStyle(isLast: row.id == rows.last?.id, isSelected: selection.contains(row.id)))
        }
    }

    // MARK: Data

    private var cleanupState: InstalledCleanupLine.State? {
        let state = model.housekeeping
        if state.isCleaningUp { return .cleaning }
        if let bytes = state.reclaimableBytes, bytes >= Self.cleanupThreshold { return .reclaimable(bytes) }
        return nil
    }

    /// Rows whose name contains every word of the filter, ignoring case and accents.
    private func matching(_ rows: [InstalledRow]) -> [InstalledRow] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return rows }
        return rows.filter { row in
            words.allSatisfy { row.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    private func makeRows() -> [InstalledRow] {
        let failures = model.latestFailures()
        return model.installedApps.map { app in
            let package = model.installedPackage(for: app.id)
            let failure = failures[app.id].flatMap { failure in
                failure.failureMessage.map { InstalledRow.Failure(operation: failure, message: $0) }
            }
            let tap = package.flatMap { model.sourceKind(of: $0.sourceID) == .homebrew ? $0.appID.tap : nil }
            return InstalledRow(app: app, version: package?.installedVersion,
                                available: model.updates[app.id]?.availableVersion, sourceID: package?.sourceID,
                                tap: tap, failure: failure)
        }
    }

    private func requestUninstall(_ ids: [AppID]) {
        // Hoppery itself goes through Uninstall Hoppery, which also removes its helpers.
        if ids.count == 1, let only = ids.first, model.isHopperyItself(only) {
            model.requestSelfUninstall()
            return
        }
        let removable = ids.filter { model.activeOperation(for: $0) == nil && !model.isHopperyItself($0) }
        guard !removable.isEmpty else { return }
        uninstallRequest = UninstallRequest(appIDs: removable)
    }

    /// The empty state of one side of the Casks | Formulae switch.
    private static func emptySide(_ variant: KindNoun.Variant) -> (title: String, message: String) {
        switch variant {
        case .apps:
            (String(localized: "No Apps Installed", bundle: #bundle),
             String(localized: "Apps you get in Hoppery appear here.", bundle: #bundle))
        case .casks:
            (String(localized: "No Casks Installed", bundle: #bundle),
             String(localized: "Casks you get in Hoppery appear here.", bundle: #bundle))
        case .commandLineTools:
            (String(localized: "No Command Line Tools Installed", bundle: #bundle),
             String(localized: "Command line tools you get in Hoppery appear here.", bundle: #bundle))
        case .formulae:
            (String(localized: "No Formulae Installed", bundle: #bundle),
             String(localized: "Formulae you get in Hoppery appear here.", bundle: #bundle))
        }
    }
}

// MARK: - Model

/// Installed's sections by kind, each headed in the mode's words.
struct InstalledGroups {
    struct Section {
        let title: String
        let rows: [InstalledRow]
    }

    let sections: [Section]

    init(rows: [InstalledRow], preferences: Preferences) {
        let byKind = Dictionary(grouping: rows, by: \.app.listedKind)
        sections = PackageKind.allCases.compactMap { kind in
            byKind[kind].map { Section(title: preferences.noun(for: kind).pluralTitle, rows: $0) }
        }
    }
}

// MARK: - Row styles

/// The page margins of a page that is a `List`. A Mac `List` ignores `contentMargins`, so the sides are safe-area
/// padding and the top and bottom are rows (`PageRow`). The inset style adds its own space around the rows, which the
/// padding subtracts so the text starts at the page margin.
nonisolated enum ListPage {
    /// The inset style's own space before a row's content.
    static let styleSide: CGFloat = 16
    /// The inset style's own space above the first row and below the last.
    static let styleVertical: CGFloat = 10
    static let scrollPadding: CGFloat = Theme.Spacing.pageMargin - styleSide
}

/// A list row that isn't an app (a header, a notice): not selectable, no hairlines, the given space above and below.
/// The space is padding, not row insets: a Mac `List` doesn't apply vertical row insets as given.
struct PageRow: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat
    var leading: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.top, top)
            .padding(.bottom, bottom)
            .listRowInsets(EdgeInsets(top: 0, leading: leading, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .selectionDisabled()
    }
}

/// An app row of a My Apps list, with the hairline under it starting at the text; none under the last row of a
/// section or under the selection.
struct AppRowStyle: ViewModifier {
    let isLast: Bool
    var isSelected = false

    func body(content: Content) -> some View {
        content
            .padding(.vertical, LibraryRowMetrics.rowPadding)
            .listRowInsets(EdgeInsets())
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + LibraryRowMetrics.textInset }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparator(isLast || isSelected ? .hidden : .visible, edges: .bottom)
    }
}

private struct EmptyRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, minHeight: 420)
            .modifier(PageRow(top: 0, bottom: 0))
    }
}

/// A spinner while the installed apps are read again; it keeps its place while hidden.
private struct RefreshingIndicator: View {
    let isShown: Bool

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .opacity(isShown ? 1 : 0)
            .help(localized("Refreshing"))
            .accessibilityLabel(localized("Refreshing"))
            .accessibilityHidden(!isShown)
    }
}

// MARK: - Cleanup

/// The list's last line: how much a cleanup would free, with Clean Up, or "Cleaning up…" while it runs.
private struct InstalledCleanupLine: View {
    enum State {
        case cleaning
        case reclaimable(Int64)
    }

    let state: State

    @EnvironmentModel private var model

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            switch state {
            case .cleaning:
                ProgressView().controlSize(.small)
                Text("Cleaning up…", bundle: #bundle).secondaryText()
            case .reclaimable(let bytes):
                Text("Old versions and downloads use \(Formatters.byteSize(bytes))", bundle: #bundle)
                    .secondaryText()
                    .monospacedDigit()
                Button(localized("Clean Up")) { Task { await model.cleanUpNow() } }
                    .pillButton(.neutral)
                    .disabled(!model.canCleanUp)
                    .help(localized("Removes old versions and downloads you no longer need"))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: PillSize.small.height)
    }
}

// MARK: - Previews

#Preview("Installed") {
    let model = HopperyModel.preview(expertMode: true)
    model.update(.cask("iterm2"))
    return BrewPreviewPair(padding: 0) {
        NavigationStack { InstalledView() }
    }
    .environment(model)
    .frame(width: 1700, height: 560)
}

#Preview("Installed, apps only") {
    NavigationStack {
        InstalledView()
    }
    .environment(HopperyModel.preview())
    .frame(width: 900, height: 600)
}

#Preview("Loading") {
    BrewPreviewPair(padding: 0) {
        NavigationStack { InstalledView() }
    }
    .environment(HopperyModel.previewFirstLaunch())
    .frame(width: 1600, height: 600)
}
