//
//  UpdatesView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The Updates page: the header with Check for Updates and Update All, notices, missing package managers, the
/// available updates and Recently Updated. In expert mode it shows one side at a time (`LibraryKindSwitch`).
public struct UpdatesView: View {
    @EnvironmentModel private var model

    /// The last known value of every update shown, so a row keeps its content while its update finishes.
    @State private var knownUpdates: [AppID: PendingUpdate] = [:]
    /// The operations of the current Update All run (empty when none runs).
    @State private var batch: [BrewOperation] = []
    @AppStorage(LibraryKindSwitch.updatesKey) private var shownKind: PackageKind = .cask

    public init() {}

    public var body: some View {
        let pending = model.pendingUpdates
        let finishing = finishingUpdates(excluding: Set(pending.map(\.appID)))
        let allItems = merge(pending, finishing).compactMap { update in
            model.app(update.appID).map { UpdateItem(update: update, app: $0) }
        }
        let switchesKind = model.preferences.expertMode && !allItems.isEmpty
        let isShown = { (app: CatalogApp?) in !switchesKind || app?.listedKind == shownKind }
        let items = allItems.filter { isShown($0.app) }
        let updatable = pending.map(\.appID).filter { model.activeOperation(for: $0) == nil && isShown(model.app($0)) }
        let shownIDs = Set(items.map(\.app.id))
        let recent = recentlyUpdated(excluding: Set(allItems.map(\.app.id))).filter { isShown($0.app) }
        let showsNoHomebrew = AvailableUpdates.showsNoHomebrew(model: model, items: items)
        // Without Homebrew the empty state offers to install it; a manager row saying the same would repeat it.
        let managers = showsNoHomebrew ? [] : PackageManagerRows.kinds(model: model)
        let notices = noticeList(hasItems: !items.isEmpty)

        let showsUpdateAll = !updatable.isEmpty || !batch.isEmpty
            || model.activeOperations.contains(where: { $0.kind == .update && isShown($0.appID.flatMap { model.app($0) }) })

        PageScroll(title: String(localized: "Updates", bundle: #bundle)) {
            UpdatesHeader(showsUpdateAll: showsUpdateAll, updatable: updatable, batch: $batch)
                .padding(.bottom, notices.isEmpty || switchesKind ? Theme.Spacing.headerGap : NoticeCard.spacing)

            if switchesKind {
                LibraryKindSwitch(kind: $shownKind,
                                  counts: Dictionary(grouping: allItems, by: \.app.listedKind).mapValues(\.count))
                    .padding(.bottom, notices.isEmpty ? Theme.Spacing.headerGap : NoticeCard.spacing)
            }

            ForEach(notices) { notice in
                UpdatesNoticeView(notice: notice)
                    .padding(.bottom, notice.id == notices.last?.id ? Theme.Spacing.headerGap : NoticeCard.spacing)
                    .transition(.opacity)
            }

            if !managers.isEmpty {
                PackageManagerRows(kinds: managers)
                    .padding(.bottom, items.isEmpty ? 0 : Theme.Spacing.groupGap)
            }

            AvailableUpdates(items: items, hasManagerRows: !managers.isEmpty,
                             shownKind: switchesKind ? shownKind : nil)

            if !recent.isEmpty {
                RecentlyUpdated(items: recent)
                    .padding(.top, Theme.Spacing.groupGap)
            }
        }
        // A finished update leaves the list and shows up under Recently Updated in the same moment.
        .brewAnimation(Theme.Motion.smooth, value: shownIDs)
        // The switch shows the other side at once, as a segmented control does.
        .animation(nil, value: shownKind)
        .brewAnimation(Theme.Motion.fade, value: notices.map(\.id))
        .brewAnimation(Theme.Motion.smooth, value: recent.map(\.id))
        .brewAnimation(Theme.Motion.smooth, value: managers)
        .onChange(of: pending, initial: true) { _, updates in
            for update in updates { knownUpdates[update.appID] = update }
        }
    }

    /// A blocked manager and a failed check show only above updates; without any, the empty state says it.
    private func noticeList(hasItems: Bool) -> [UpdatesNotice] {
        var notices: [UpdatesNotice] = []
        if let notice = model.visibleHomebrewNotice { notices.append(.homebrew(notice)) }
        if model.needsAppManagement { notices.append(.appManagement) }
        if hasItems, let blocked = model.activeBlocker { notices.append(.blocker(blocked)) }
        if hasItems, let failure = model.lastUpdateCheckFailure { notices.append(.checkFailure(failure)) }
        return notices
    }

    /// Updates that are still running after the model already dropped them (their last step, refreshing the
    /// installed apps): their rows stay until the update is done, then they move to Recently Updated.
    private func finishingUpdates(excluding pending: Set<AppID>) -> [PendingUpdate] {
        model.activeOperations.compactMap { operation in
            guard operation.kind == .update, let id = operation.appID, !pending.contains(id) else { return nil }
            return knownUpdates[id]
        }
    }

    /// Pending updates with the finishing ones back in their alphabetical place, so nothing jumps.
    private func merge(_ pending: [PendingUpdate], _ finishing: [PendingUpdate]) -> [PendingUpdate] {
        guard !finishing.isEmpty else { return pending }
        func key(_ update: PendingUpdate) -> String {
            HopperyModel.sortKey(model.app(update.appID)?.name ?? update.token)
        }
        return (pending + finishing).sorted { key($0) < key($1) }
    }

    /// Successful app updates of this session and those HopperyAgent made while Hoppery was closed, newest first,
    /// one per app. Command line tools only when they are shown at all, as in the list of updates.
    private func recentlyUpdated(excluding shown: Set<AppID>) -> [RecentUpdateItem] {
        let session = model.operations.reversed().compactMap { operation -> (AppID, Date)? in
            guard operation.kind == .update, operation.state == .succeeded, let id = operation.appID else { return nil }
            return (id, operation.finishedAt ?? .now)
        }
        let background = model.backgroundUpdates.map { ($0.appID, $0.date) }
        let showsCommandLine = model.preferences.showCommandLineTools
        var seen = Set<AppID>()
        var result: [RecentUpdateItem] = []
        for (id, date) in (session + background).sorted(by: { $0.1 > $1.1 }) {
            guard !shown.contains(id), seen.insert(id).inserted, let app = model.app(id),
                  showsCommandLine || !app.isCommandLine else { continue }
            result.append(RecentUpdateItem(app: app, date: date))
            if result.count >= 12 { break }
        }
        return result
    }
}

/// An available update with its catalog entry: one row of the list.
struct UpdateItem: Identifiable {
    let update: PendingUpdate
    let app: CatalogApp
    var id: AppID { app.id }
}

private struct RecentUpdateItem: Identifiable {
    let app: CatalogApp
    let date: Date
    var id: AppID { app.id }
}

/// One notice above the list.
private enum UpdatesNotice: Identifiable {
    case homebrew(HomebrewNotice)
    case appManagement
    case blocker(BlockerRequest)
    case checkFailure(String)

    var id: String {
        switch self {
        case .homebrew: "homebrew"
        case .appManagement: "app-management"
        case .blocker: "blocker"
        case .checkFailure: "check-failure"
        }
    }
}

private struct UpdatesNoticeView: View {
    let notice: UpdatesNotice

    var body: some View {
        switch notice {
        case .homebrew(let notice): HomebrewNoticeCard(notice: notice)
        case .appManagement: AppManagementCard()
        case .blocker(let request): BlockerNotice(request: request)
        case .checkFailure(let failure): CheckFailureCard(failure: failure)
        }
    }
}

// MARK: - Recently updated

private struct RecentlyUpdated: View {
    let items: [RecentUpdateItem]

    @EnvironmentModel private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LibrarySectionHeader(String(localized: "Recently Updated", bundle: #bundle))
                .padding(.bottom, Theme.Spacing.groupHeaderGap)
            LiveDate(interval: .seconds(60)) { now in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        HairlineRow(showsSeparator: item.id != items.last?.id) {
                            InstalledListRow(app: item.app, link: item.app.id) {
                                Text(detail(for: item, now: now))
                                    .monospacedDigit()
                            } trailing: {
                                GetButton(app: item.app)
                            }
                            .appContextMenu(item.app)
                        }
                    }
                }
            }
        }
    }

    /// "4.0.2 · Updated 5 min ago".
    private func detail(for item: RecentUpdateItem, now: Date) -> String {
        var parts: [String] = []
        if let version = model.installedPackage(for: item.app.id)?.installedVersion {
            parts.append(Formatters.version(version))
        }
        let updated = Formatters.relativeDateInSentence(item.date, now: now)
        parts.append(String(localized: "Updated \(updated)", bundle: #bundle))
        return parts.joined(separator: " · ")
    }
}

// MARK: - App Management

/// macOS refused to replace or remove an app without App Management. Hoppery checks again when the window becomes
/// active after System Settings was opened.
private struct AppManagementCard: View {
    @EnvironmentModel private var model
    @Environment(\.appearsActive) private var appearsActive
    @State private var openedSettings = false

    var body: some View {
        NoticeCard(
            symbol: "lock.app.dashed",
            title: String(localized: "Hoppery needs permission to update apps", bundle: #bundle),
            message: String(localized: "Turn on Hoppery under Privacy & Security → App Management, then try again.",
                            bundle: #bundle),
            action: (title: String(localized: "Open System Settings", bundle: #bundle), run: {
                openedSettings = true
                model.openAppManagementSettings()
            })
        )
        .onChange(of: appearsActive) { _, active in
            guard active, openedSettings else { return }
            Task { await model.refreshAppManagement() }
        }
    }
}

/// Some sources couldn't be checked, so their entries are from an earlier check.
private struct CheckFailureCard: View {
    let failure: String

    @EnvironmentModel private var model

    var body: some View {
        NoticeCard(
            symbol: "exclamationmark.triangle.fill",
            title: String(localized: "Some updates may be missing", bundle: #bundle),
            message: String(localized: "Check your internet connection, then try again.", bundle: #bundle),
            failure: failure,
            isWorking: model.isCheckingForUpdates,
            action: (title: String(localized: "Try Again", bundle: #bundle),
                     run: { Task { await model.checkForUpdates() } })
        )
    }
}

// MARK: - Previews

#Preview("Updates") {
    let model = HopperyModel.preview(expertMode: true)
    model.update(.cask("iterm2"))
    return BrewPreviewPair(padding: 0) {
        NavigationStack { UpdatesView() }
    }
    .environment(model)
    .frame(width: 1800, height: 860)
}

#Preview("Updates, expert mode") {
    NavigationStack {
        UpdatesView()
    }
    .environment(HopperyModel.preview(expertMode: true))
    .frame(width: 1000, height: 860)
}

#Preview("Updating all") {
    let model = HopperyModel.preview(expertMode: true)
    return NavigationStack {
        UpdatesView()
    }
    .environment(model)
    .frame(width: 1000, height: 860)
    .task {
        try? await Task.sleep(for: .seconds(1))
        await model.updateAll()
    }
}

#Preview("Homebrew needs attention") {
    NavigationStack {
        UpdatesView()
    }
    .environment(HopperyModel.previewHousekeeping(notice: .repairNeedsPermission))
    .frame(width: 1000, height: 700)
}

#Preview("First launch") {
    BrewPreviewPair(padding: 0) {
        NavigationStack { UpdatesView() }
    }
    .environment(HopperyModel.previewFirstLaunch())
    .frame(width: 1600, height: 640)
}

#Preview("Couldn’t check for updates") {
    let model = HopperyModel.previewOffline([.homebrew, .zerobrew])
    return NavigationStack {
        UpdatesView()
    }
    .environment(model)
    .frame(width: 1000, height: 700)
    .task { await model.previewCheckForUpdates() }
}
