//
//  InstalledCells.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// The rows of the My Apps lists (Installed, Recently Updated, On Other Macs) and Installed's context menu.

// MARK: - Row

/// One app in a My Apps list: icon, name over one secondary line, then the row's controls. The text uses the system
/// label styles, so it turns white on a selected row. With `link`, the icon and text push the app's page; without
/// it (Installed), a click selects the row.
struct InstalledListRow<Icon: View, Detail: View, Trailing: View>: View {
    let name: String
    var link: AppID?
    @ViewBuilder let icon: Icon
    @ViewBuilder let detail: Detail
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            if let link {
                NavigationLink(value: link) {
                    lead.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(localized("Shows details"))
            } else {
                lead
            }
            trailing
        }
    }

    private var lead: some View {
        HStack(spacing: Theme.Spacing.m) {
            icon
                .frame(width: Theme.IconSize.row, height: Theme.IconSize.row)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(name)
                    .font(Theme.Typography.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                detail
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            // The name keeps its room; the detail line gives way first.
            .layoutPriority(1)
            // 0 here: the outer stack's spacing is the whole gap before the controls.
            Spacer(minLength: 0)
        }
    }
}

extension InstalledListRow where Icon == AppIconView {
    init(app: CatalogApp, link: AppID? = nil, @ViewBuilder detail: () -> Detail, @ViewBuilder trailing: () -> Trailing) {
        self.init(name: app.name, link: link, icon: { AppIconView(app: app, size: Theme.IconSize.row) },
                  detail: detail, trailing: trailing)
    }
}

/// Sizes of the My Apps rows (`InstalledListRow`).
nonisolated enum LibraryRowMetrics {
    /// Where the name starts; the hairlines between rows begin here.
    static let textInset: CGFloat = Theme.IconSize.row + Theme.Spacing.m
    static let rowPadding: CGFloat = Theme.Spacing.s
}

/// A My Apps row outside a `List`, with its vertical padding and the hairline under it.
struct HairlineRow<Content: View>: View {
    let showsSeparator: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.vertical, LibraryRowMetrics.rowPadding)
            if showsSeparator {
                Divider()
                    .padding(.leading, LibraryRowMetrics.textInset)
            }
        }
    }
}

// MARK: - Installed row parts

/// The line under an installed app's name: the version (with the available one), then facts such as its source and
/// "Updates itself", joined by " · "; after a failed action, what went wrong instead.
struct InstalledDetailLine: View {
    let row: InstalledRow
    /// The list has apps from more than one source, or expert mode is on.
    let showsSource: Bool

    @EnvironmentModel private var model

    var body: some View {
        if let failure = row.failure {
            FailureLine(message: failureLine(failure.operation.kind, failure.message), lineLimit: 1)
        } else {
            let facts = facts()
            let version = VersionChangeText.text(installed: row.version, available: row.available)
            Group {
                if facts.isEmpty {
                    version
                } else if row.version == nil, row.available == nil {
                    Text(verbatim: facts.joined(separator: " · "))
                } else {
                    Text("\(version) · \(facts.joined(separator: " · "))", bundle: #bundle)
                }
            }
            .monospacedDigit()
            .truncationMode(.tail)
            // Only rows that carry it get a tooltip: each one is a tracking area hit-tested while the list scrolls.
            .modifier(DeprecationHelp(app: row.app))
        }
    }

    private func facts() -> [String] {
        var facts: [String] = []
        if showsSource, let source = row.sourceFact(expertMode: model.preferences.expertMode) {
            facts.append(source)
        }
        let preferences = model.preferences
        if row.app.autoUpdates && !preferences.includeSelfUpdatingApps {
            facts.append(String(localized: "Updates itself", bundle: #bundle))
        } else if preferences.autoUpdateApps, preferences.autoUpdateExclusions.contains(row.id) {
            facts.append(String(localized: "Manual", bundle: #bundle))
        }
        if row.app.isDeprecated {
            facts.append(row.app.retirement?.failsGatekeeper == true
                ? String(localized: "Not verified by Apple", bundle: #bundle)
                : String(localized: "No longer maintained", bundle: #bundle))
        }
        return facts
    }
}

/// The reason behind "No longer maintained" or "Not verified by Apple", as a tooltip on the rows that say it.
private struct DeprecationHelp: ViewModifier {
    let app: CatalogApp

    func body(content: Content) -> some View {
        if app.isDeprecated {
            content.help(text)
        } else {
            content
        }
    }

    /// Disabled: Homebrew no longer installs or updates it. Deprecated: it still does, for now.
    private var text: String {
        let isDisabled = app.retirement?.isDisabled == true
        if app.retirement?.failsGatekeeper == true {
            return isDisabled
                ? String(localized: "Apple hasn’t verified \(app.name), so Homebrew no longer updates it.", bundle: #bundle)
                : String(localized: "Apple hasn’t verified \(app.name), so Homebrew will soon stop updating it.",
                         bundle: #bundle)
        }
        return isDisabled
            ? String(localized: "\(app.name) is no longer maintained, and Homebrew no longer updates it.", bundle: #bundle)
            : String(localized: "\(app.name) is no longer maintained, so it may stop getting updates.", bundle: #bundle)
    }
}

/// The trailing controls of an Installed row: the Get pill (Open, Update, progress), then "Uninstall…".
struct InstalledRowActions: View {
    let row: InstalledRow
    let uninstall: ([AppID]) -> Void

    @EnvironmentModel private var model

    var body: some View {
        let isBusy = model.activeOperation(for: row.id) != nil
        HStack(spacing: Theme.Spacing.m) {
            // Everything here is installed, so a tool gets no "Installed" mark.
            GetButton(app: row.app, showsInstalledMark: false)
            UninstallTextButton(name: row.name) { uninstall([row.id]) }
                .disabled(isBusy)
        }
    }
}

/// "Uninstall…" as red text. On a selected row it turns white with the rest of the row: red on the accent can't be
/// read.
private struct UninstallTextButton: View {
    let name: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Button(role: .destructive, action: action) {
            Text("Uninstall…", bundle: #bundle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
                .frame(minHeight: PillSize.small.height)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        // Every row has this button, so VoiceOver names the app.
        .accessibilityLabel(localized("Uninstall \(name)…"))
    }

    private var color: AnyShapeStyle {
        if prominence == .increased { return AnyShapeStyle(.primary) }
        return isEnabled ? AnyShapeStyle(Color.brewDanger) : AnyShapeStyle(Color.brewDanger.opacity(0.4))
    }
}

/// A still placeholder in the shape of an Installed row, while the installed apps load.
struct InstalledPlaceholderRow: View {
    let index: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            // The icon body is about 80 % of its frame (the macOS icon grid), as `UpdateRowsSkeleton` draws it.
            SkeletonShape(width: Theme.IconSize.row * 0.8, height: Theme.IconSize.row * 0.8,
                          radius: Theme.Radius.icon(for: Theme.IconSize.row * 0.8))
                .frame(width: Theme.IconSize.row, height: Theme.IconSize.row)
            VStack(alignment: .leading, spacing: 7) {
                SkeletonShape(width: 140 - CGFloat(index % 3) * 22, height: 11)
                SkeletonShape(width: 96 + CGFloat(index % 2) * 30, height: 9)
            }
            Spacer(minLength: Theme.Spacing.m)
            SkeletonShape.pill()
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Right-click menu

/// The context menu for the selected rows of Installed.
struct InstalledActions: View {
    let ids: Set<AppID>
    let uninstall: ([AppID]) -> Void

    @EnvironmentModel private var model
    @Environment(\.showAppDetails) private var showDetails

    var body: some View {
        let apps = ids.compactMap { model.app($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let idle = apps.filter { model.activeOperation(for: $0.id) == nil }
        let openable = apps.filter { model.isOpenableApp($0.id) }
        let updatable = idle.filter { model.updates[$0.id] != nil && model.installedPackage(for: $0.id) != nil }
        // Automatic updates leave apps that update themselves alone unless Settings includes them.
        let managed = apps.filter {
            model.installedPackage(for: $0.id) != nil
                && (model.preferences.includeSelfUpdatingApps || !$0.autoUpdates)
        }
        let commands = apps.compactMap { model.commandPreview(.install, for: $0.id) }
        let failed = apps.count == 1 && idle.count == 1
            ? model.latestFailures()[apps[0].id].flatMap { OperationRetry.canRetry($0) ? $0 : nil }
            : nil

        Button(localized("Show Details")) {
            if let app = apps.first { showDetails(app.id) }
        }
        .disabled(apps.count != 1)

        Divider()

        // No ⌘O: that is File → Open App List…
        Button(localized("Open")) {
            for app in openable { model.open(app.id) }
        }
        .disabled(openable.isEmpty)
        Button(updatable.count > 1 ? localized("Update \(updatable.count) Apps") : localized("Update")) {
            for app in updatable { model.update(app.id) }
        }
        .disabled(updatable.isEmpty)
        if let failed {
            RetryButton(operation: failed, model: model) { id in uninstall([id]) }
        }

        Divider()

        Button(localized("Show in Finder")) {
            for app in openable { model.revealInFinder(app.id) }
        }
        .disabled(openable.isEmpty)
        if model.preferences.expertMode {
            Button(commands.count > 1 ? localized("Copy Install Commands") : localized("Copy Install Command")) {
                Clipboard.copy(commands.joined(separator: "\n"))
            }
            .disabled(commands.isEmpty)
        }

        if !managed.isEmpty {
            Divider()

            Toggle(localized("Update Automatically"), isOn: Binding(
                get: {
                    model.preferences.autoUpdateApps
                        && managed.allSatisfy { !model.preferences.autoUpdateExclusions.contains($0.id) }
                },
                set: { enabled in
                    for app in managed { model.preferences.setAutoUpdate(enabled, for: app.id) }
                }
            ))
            .disabled(!model.preferences.autoUpdateApps)
        }

        Divider()

        Button(idle.count > 1 ? localized("Uninstall \(idle.count) Apps…") : localized("Uninstall…"),
               role: .destructive) {
            uninstall(idle.map(\.id))
        }
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled(idle.isEmpty)
    }
}

// MARK: - Model

/// One installed app as Installed lists it.
nonisolated struct InstalledRow: Identifiable {
    /// The app's latest action, when it failed: the row says what went wrong instead of its facts.
    struct Failure {
        let operation: BrewOperation
        let message: String
    }

    let app: CatalogApp
    /// The installed version, when known.
    let version: String?
    /// The version an update would install.
    let available: String?
    /// Where it was installed from.
    let sourceID: SourceID?
    /// The developer's source (tap) of a Homebrew package that comes from one, "user/repo".
    let tap: String?
    let failure: Failure?

    var id: AppID { app.id }
    var name: String { app.name }

    /// "From acme/apps" (standard mode: "From a developer’s source") or "zerobrew"; nil for Homebrew's own apps.
    func sourceFact(expertMode: Bool) -> String? {
        if sourceID == .zerobrew { return "zerobrew" }
        if let tap {
            return expertMode
                ? String(localized: "From \(tap)", bundle: #bundle)
                : String(localized: "From a developer’s source", bundle: #bundle)
        }
        return nil
    }

    /// A tap's name, "zerobrew" or "homebrew".
    var sourceKey: String {
        if sourceID == .zerobrew { return "zerobrew" }
        return tap ?? "homebrew"
    }
}

@MainActor
extension HopperyModel {
    /// A Mac app whose bundle Hoppery found or knows the path of.
    func isOpenableApp(_ id: AppID) -> Bool {
        guard let app = app(id), !app.isCommandLine, !isAppMissing(id) else { return false }
        return canOpen(id) || installedPackage(for: id)?.appPath != nil || externallyInstalled[id] != nil
    }
}
