//
//  HomebrewPage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// Expert mode's page for Homebrew and zerobrew, in place of Settings → Sources and Storage: one group per topic
/// (Homebrew, zerobrew, Sources, Storage), each switch beside what it automates.
public struct HomebrewView: View {
    @EnvironmentModel private var model

    public init() {}

    public var body: some View {
        let zerobrew = model.source(SourceKind.zerobrew.sourceID)
        let showsZerobrew = model.showsZerobrew || zerobrew?.isEnabled == true
        PageScroll(title: "Homebrew") {
            HomebrewHeader()
                .padding(.bottom, Theme.Spacing.headerGap)
            // Decided from the offered width in the layout pass, so nothing feeds back into the layout.
            PageGrid(spacing: HomebrewPageMetrics.groupGap) {
                HomebrewGroup()
                if showsZerobrew {
                    ZerobrewGroup()
                }
                SourcesSummaryGroup()
                StorageGroup()
            }
        }
    }
}

/// The page's own rhythm, built from the spacing tokens.
private enum HomebrewPageMetrics {
    /// Between groups, across and down.
    static let groupGap = Theme.Spacing.xxl
    static let rowIcon: CGFloat = 32
    /// A package manager's logo before its group's title.
    static let titleIcon: CGFloat = 20
    static let rowHorizontal = Theme.Spacing.l
    static let rowVertical = Theme.Spacing.m
    static let rowMinHeight: CGFloat = 48
    /// Sub-rows (the checked line under a notice) start at the text column.
    static let subRowIndent = rowHorizontal + rowIcon + Theme.Spacing.m
}

/// The groups in two equal columns, each row as tall as its taller group, from 900 pt; otherwise one under the other.
private struct PageGrid: Layout {
    var spacing: CGFloat

    private func columnWidth(_ width: CGFloat) -> CGFloat? {
        width >= 900 ? ((width - spacing) / 2).rounded(.down) : nil
    }

    private func rows(for width: CGFloat, subviews: Subviews) -> (column: CGFloat, heights: [CGFloat], perRow: Int) {
        if let column = columnWidth(width) {
            let heights = stride(from: 0, to: subviews.count, by: 2).map { start in
                subviews[start..<min(start + 2, subviews.count)]
                    .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
                    .max() ?? 0
            }
            return (column, heights, 2)
        }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return (width, heights, 1)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 1000
        let layout = rows(for: width, subviews: subviews)
        let gaps = spacing * CGFloat(max(layout.heights.count - 1, 0))
        return CGSize(width: width, height: layout.heights.reduce(0, +) + gaps)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = rows(for: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, height) in layout.heights.enumerated() {
            for position in 0..<layout.perRow {
                let index = row * layout.perRow + position
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(position) * (layout.column + spacing)
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: layout.column, height: nil))
            }
            y += height + spacing
        }
    }
}

// MARK: - Header

private struct HomebrewHeader: View {
    @EnvironmentModel private var model

    var body: some View {
        let status = model.managerStatus[.homebrew] ?? .unknown
        PageHeader(title: "Homebrew", subtitle: summary(status), icon: {
            SourceIcon(kind: .homebrew, size: PageHeader<EmptyView, EmptyView>.iconSize)
                .accessibilityHidden(true)
        }) {
            HomebrewUpdateButton(status: status)
        }
    }

    /// "Version 7.0.15 · Updated 2 days ago". The path is in the Homebrew row.
    private func summary(_ status: BackendStatus) -> String {
        guard status.isInstalled else {
            return status == .unknown
                ? String(localized: "Checking…", bundle: #bundle)
                : String(localized: "Not installed", bundle: #bundle)
        }
        var parts: [String] = [
            status.version.map { String(localized: "Version \(Formatters.version($0))", bundle: #bundle) }
                ?? String(localized: "Installed", bundle: #bundle)
        ]
        if let updated = model.lastManagerUpdate(.homebrew) {
            parts.append(String(localized: "Updated \(Formatters.relativeDateInSentence(updated))", bundle: #bundle))
        }
        return parts.joined(separator: " · ")
    }
}

/// "Update Homebrew"; the primary pill only when a newer version is known ("Update to 7.0.16").
private struct HomebrewUpdateButton: View {
    let status: BackendStatus

    @EnvironmentModel private var model

    var body: some View {
        let newer = model.managerUpdates[.homebrew]
        let isRunning = model.activeManagerOperation(.maintenance, for: .homebrew) != nil
        Group {
            if isRunning {
                Button {} label: {
                    HStack(spacing: Theme.Spacing.s) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Updating…", bundle: #bundle)
                    }
                }
                .pillButton(newer == nil ? .neutral : .primary, size: .large)
                .disabled(true)
            } else if let newer {
                Button(localized("Update to \(Formatters.version(newer))")) { model.updateManager(.homebrew) }
                    .pillButton(.primary, size: .large)
            } else {
                Button(localized("Update Homebrew")) { model.updateManager(.homebrew) }
                    .pillButton(.neutral, size: .large)
            }
        }
        .disabled(!status.isUsable)
        .help(localized("Runs brew update"))
    }
}

// MARK: - Groups

/// A titled card of rows divided by hairlines, with an optional footer for what holds for several of its rows.
private struct PageGroup<Trailing: View, Content: View>: View {
    let title: String
    var kind: SourceKind?
    var tag: String?
    var footer: String?
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.groupHeaderGap) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                if let kind {
                    // The tile without an app icon's margin, as tall as the title's capitals look.
                    SourceIcon(kind: kind, size: HomebrewPageMetrics.titleIcon, fillsFrame: true)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                        .accessibilityHidden(true)
                }
                Text(title)
                    .panelTitle()
                if let tag {
                    RowTag(text: tag)
                }
                Spacer(minLength: Theme.Spacing.s)
                trailing
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Divider().padding(.leading, HomebrewPageMetrics.rowHorizontal)
                        }
                        row
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardChrome()
            if let footer {
                Text(footer)
                    .secondaryText()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, HomebrewPageMetrics.rowHorizontal)
            }
        }
    }
}

extension PageGroup where Trailing == EmptyView {
    init(title: String, kind: SourceKind? = nil, tag: String? = nil, footer: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, kind: kind, tag: tag, footer: footer, trailing: { EmptyView() }, content: content)
    }
}

/// One row: an optional icon, the title with lines under it, and whatever sits at the trailing edge.
private struct PageRow<Leading: View, Detail: View, Trailing: View>: View {
    let title: String
    let indented: Bool
    /// A setting ("Update automatically"): its name in regular weight.
    let regular: Bool
    let leading: Leading
    let detail: Detail
    let trailing: Trailing

    init(_ title: String, indented: Bool = false, regular: Bool = false,
         @ViewBuilder leading: () -> Leading = { EmptyView() },
         @ViewBuilder detail: () -> Detail = { EmptyView() },
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.indented = indented
        self.regular = regular
        self.leading = leading()
        self.detail = detail()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            if Leading.self != EmptyView.self {
                leading
                    .frame(width: HomebrewPageMetrics.rowIcon, height: HomebrewPageMetrics.rowIcon)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title)
                    .font(indented || regular ? Theme.Typography.body : Theme.Typography.rowTitle)
                    .foregroundStyle(.brewTextPrimary)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.leading, indented ? HomebrewPageMetrics.subRowIndent : HomebrewPageMetrics.rowHorizontal)
        .padding(.trailing, HomebrewPageMetrics.rowHorizontal)
        .padding(.vertical, HomebrewPageMetrics.rowVertical)
        .frame(minHeight: HomebrewPageMetrics.rowMinHeight)
    }
}

/// "Required", "Beta".
private struct RowTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.caption.weight(.semibold))
            .foregroundStyle(.brewTextSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, Theme.Spacing.xxs)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.brewFill))
    }
}

/// What `brew doctor` found, the health and update switches, and where Homebrew is installed. Under a notice the
/// status row stays, so a cause fixed outside Hoppery can be checked again right away.
private struct HomebrewGroup: View {
    @EnvironmentModel private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        let state = model.housekeeping
        PageGroup(title: "Homebrew", kind: .homebrew, tag: String(localized: "Required", bundle: #bundle),
                  footer: AutoUpdateRow.footer) {
            if !state.isCheckingHealth, let notice = model.visibleHomebrewNotice {
                HomebrewNoticeCard(notice: notice, embedded: true)
                PageRow(checkedTitle(state), indented: true) {
                    EmptyView()
                } trailing: {
                    checkNowButton(state)
                }
            } else {
                PageRow(title(state)) {
                    symbol(state)
                } detail: {
                    if !state.isCheckingHealth, let checked = state.record.lastHealthCheck {
                        Text("Checked \(Formatters.relativeDateInSentence(checked))", bundle: #bundle).secondaryText()
                    }
                } trailing: {
                    checkNowButton(state)
                }
            }
            UpkeepSwitchRow(title: String(localized: "Check health daily", bundle: #bundle),
                            command: "brew doctor --json", isOn: $preferences.dailyHealthCheck)
            AutoUpdateRow(kind: .homebrew, isOn: $preferences.autoUpdateHomebrew, isEnabled: true)
            PageRow(String(localized: "Location", bundle: #bundle), regular: true) {
                EmptyView()
            } detail: {
                ManagerStatusLines(kind: .homebrew, style: .path)
            } trailing: {
                // Update is the header's button; here only Install (when missing) and the progress.
                ManagerActionButton(kind: .homebrew, offersUpdate: false)
            }
            .contextMenu {
                ManagerPathMenuItems(kind: .homebrew)
                if let homepage = model.source(SourceKind.homebrew.sourceID)?.homepage, homepage.isWebURL {
                    Divider()
                    Button(localized("Open Website")) { NSWorkspace.shared.open(homepage) }
                }
            }
        }
    }

    private func checkNowButton(_ state: Housekeeping) -> some View {
        Button(localized("Check Now")) { Task { await model.checkHealthNow() } }
            .disabled(state.isCheckingHealth)
    }

    /// Under a notice: never "No problems found".
    private func checkedTitle(_ state: Housekeeping) -> String {
        guard let checked = state.record.lastHealthCheck else {
            return String(localized: "Not checked yet", bundle: #bundle)
        }
        return String(localized: "Checked \(Formatters.relativeDateInSentence(checked))", bundle: #bundle)
    }

    private func title(_ state: Housekeeping) -> String {
        if state.isCheckingHealth { return String(localized: "Checking…", bundle: #bundle) }
        guard state.record.lastHealthCheck != nil else { return String(localized: "Not checked yet", bundle: #bundle) }
        // A hidden notice is still a finding: don't call that "no problems".
        return state.record.notices.isEmpty
            ? String(localized: "No problems found", bundle: #bundle)
            : String(localized: "Nothing needs your attention", bundle: #bundle)
    }

    @ViewBuilder
    private func symbol(_ state: Housekeeping) -> some View {
        if state.isCheckingHealth {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(localized("Checking"))
        } else {
            Image(systemName: state.record.lastHealthCheck == nil ? "questionmark.circle" : "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(.brewTextSecondary)
                .accessibilityHidden(true)
        }
    }
}

/// zerobrew's switch, its update switch, which manager formulae come from first, and where it is installed. The
/// rows under the switch are dimmed while it is off.
private struct ZerobrewGroup: View {
    @EnvironmentModel private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        let zerobrew = model.source(SourceKind.zerobrew.sourceID)
        let isOn = zerobrew?.isEnabled == true
        PageGroup(title: "zerobrew", kind: .zerobrew, tag: String(localized: "Beta", bundle: #bundle),
                  footer: String(localized: "zerobrew installs formulae and casks that are only command line programs. Mac apps always come from Homebrew.",
                                 bundle: #bundle)) {
            PageRow(String(localized: "Use zerobrew", bundle: #bundle)) {
                EmptyView()
            } detail: {
                ManagerStatusLines(kind: .zerobrew, style: .version)
            } trailing: {
                HStack(spacing: Theme.Spacing.m) {
                    ManagerActionButton(kind: .zerobrew)
                    if let zerobrew {
                        Toggle(localized("Use zerobrew"), isOn: Binding(
                            get: { zerobrew.isEnabled },
                            set: { on in withBrewAnimation(Theme.Motion.smooth) { model.setSource(zerobrew.id, enabled: on) } }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .goldSwitch()
                    }
                }
            }
            AutoUpdateRow(kind: .zerobrew, isOn: $preferences.autoUpdateZerobrew, isEnabled: isOn)
            if let zerobrew {
                preferredRow(zerobrew, isEnabled: isOn)
            }
            PageRow(String(localized: "Location", bundle: #bundle), regular: true) {
                EmptyView()
            } detail: {
                ManagerStatusLines(kind: .zerobrew, style: .path)
            }
            .contextMenu {
                ManagerPathMenuItems(kind: .zerobrew)
            }
        }
    }

    /// The order of the two sources, as a pop-up.
    private func preferredRow(_ zerobrew: PackageSource, isEnabled: Bool) -> some View {
        PageRow(String(localized: "Preferred for formulae", bundle: #bundle), regular: true) {
            EmptyView()
        } trailing: {
            Picker(localized("Preferred for formulae"), selection: Binding(
                get: { model.shownSources.first?.kind ?? .homebrew },
                set: { move(zerobrew, toFront: $0 == .zerobrew) }
            )) {
                Text(verbatim: "zerobrew").tag(SourceKind.zerobrew)
                Text(verbatim: "Homebrew").tag(SourceKind.homebrew)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }

    private func move(_ zerobrew: PackageSource, toFront: Bool) {
        withBrewAnimation(Theme.Motion.snappy) {
            model.moveSource(zerobrew.id, by: toFront ? -1 : 1)
        }
    }
}

/// "Update automatically" in a package manager's group. When it runs is said once under the group (`footer`).
private struct AutoUpdateRow: View {
    let kind: SourceKind
    @Binding var isOn: Bool
    let isEnabled: Bool

    static var footer: String {
        String(localized: "Automatic updates run about once a day, also while Hoppery is closed.", bundle: #bundle)
    }

    var body: some View {
        PageRow(String(localized: "Update automatically", bundle: #bundle), regular: true) {
            EmptyView()
        } trailing: {
            Toggle(localized("Update \(kind.displayName) automatically"), isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .goldSwitch()
        }
        .help(localized("About once a day, also while Hoppery is closed"))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// A switch for something Hoppery does by itself, beside what it automates, with its command under the name.
private struct UpkeepSwitchRow: View {
    let title: String
    let command: String
    @Binding var isOn: Bool

    var body: some View {
        PageRow(title, regular: true) {
            EmptyView()
        } detail: {
            CodeText(command)
        } trailing: {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .goldSwitch()
        }
    }
}

/// Homebrew's own sources and one line for all the developers' sources, which opens `SourcesView`.
private struct SourcesSummaryGroup: View {
    @EnvironmentModel private var model

    var body: some View {
        let taps = model.taps
        PageGroup(title: String(localized: "Sources", bundle: #bundle), trailing: {
            NavigationLink(localized("Manage Sources…"), value: StoreRoute.sources)
                .buttonStyle(.brewText)
        }) {
            PageRow(String(localized: "Homebrew Casks and Formulae", bundle: #bundle)) {
                SourceIcon(kind: .homebrew, size: HomebrewPageMetrics.rowIcon)
                    .accessibilityHidden(true)
            } detail: {
                // Two lines where the column is narrow: the counts are never cut.
                Text(builtInDetail).secondaryText().lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            NavigationLink(value: StoreRoute.sources) {
                PageRow(taps.isEmpty
                        ? String(localized: "No developer sources", bundle: #bundle)
                        : String(localized: "\(taps.count) developer sources", bundle: #bundle)) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 18))
                        .foregroundStyle(.brewTextSecondary)
                        .accessibilityHidden(true)
                } detail: {
                    Text(detail(taps)).secondaryText().lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.brewTextSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(LinkRowStyle())
        }
    }

    /// "Reviewed by Homebrew · 4,185 casks and 7,950 formulae".
    private var builtInDetail: String {
        let counts = Self.counts(casks: model.homebrewPackageCount(of: .cask),
                                 formulae: model.homebrewPackageCount(of: .formula))
        return String(localized: "Reviewed by Homebrew · \(counts)", bundle: #bundle)
    }

    /// "4 casks and 20 formulae": expert mode's words.
    private static func counts(casks: Int, formulae: Int) -> String {
        let casks = PackageKind.cask.noun(expert: true).count(casks)
        let formulae = PackageKind.formula.noun(expert: true).count(formulae)
        return String(localized: "\(casks) and \(formulae)", bundle: #bundle,
                      comment: "Counts of Homebrew packages, such as “4 casks and 20 formulae”.")
    }

    /// "4 casks and 20 formulae · last change 2 hours ago".
    private func detail(_ taps: [HomebrewTap]) -> String {
        guard !taps.isEmpty else { return String(localized: "Add one a developer gave you", bundle: #bundle) }
        let counts = Self.counts(casks: taps.reduce(0) { $0 + $1.listedCaskTokens.count },
                                 formulae: taps.reduce(0) { $0 + $1.formulaNames.count })
        guard let last = taps.compactMap(\.lastChange).max() else { return counts }
        return String(localized: "\(counts) · last change \(Formatters.relativeDateInSentence(last))", bundle: #bundle)
    }
}

/// The developer-sources row as one clickable target, highlighted on hover and press; the card chrome clips it.
private struct LinkRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed {
                    Rectangle().fill(.brewFill)
                }
            }
            .hoverHighlight()
    }
}

private struct StorageGroup: View {
    @EnvironmentModel private var model
    @State private var isConfirmingRemoval = false
    @State private var isClearing = false
    @State private var clearedAt: Date?

    var body: some View {
        @Bindable var preferences = model.preferences
        let state = model.housekeeping
        let isBusy = state.isCleaningUp || state.isRemovingDependencies
        PageGroup(title: String(localized: "Storage", bundle: #bundle)) {
            PageRow(String(localized: "Old versions and downloads", bundle: #bundle)) {
                EmptyView()
            } detail: {
                Text(cleanupDetail(state)).secondaryText().lineLimit(1)
            } trailing: {
                HStack(spacing: Theme.Spacing.s) {
                    if state.isCleaningUp {
                        ProgressView().controlSize(.small).accessibilityLabel(localized("Cleaning up"))
                    }
                    Button(localized("Clean Up Now")) { Task { await model.cleanUpNow() } }
                        .disabled(isBusy || !model.canCleanUp)
                }
            }
            UpkeepSwitchRow(title: String(localized: "Clean up weekly and after updates", bundle: #bundle),
                            command: "brew cleanup · zb gc", isOn: $preferences.autoCleanup)
            if !state.unneededDependencies.isEmpty {
                PageRow(String(localized: "Formulae nothing uses", bundle: #bundle)) {
                    EmptyView()
                } detail: {
                    Text(state.unneededDependencies.sentenceList)
                        .secondaryText()
                        .lineLimit(2)
                } trailing: {
                    HStack(spacing: Theme.Spacing.s) {
                        if state.isRemovingDependencies {
                            ProgressView().controlSize(.small).accessibilityLabel(localized("Removing"))
                        }
                        Button(localized("Remove…")) { isConfirmingRemoval = true }
                            .disabled(isBusy)
                    }
                }
            }
            PageRow(String(localized: "Hoppery’s cache", bundle: #bundle)) {
                EmptyView()
            } detail: {
                Text(cacheDetail).secondaryText()
            } trailing: {
                HStack(spacing: Theme.Spacing.s) {
                    if isClearing { ProgressView().controlSize(.small).accessibilityLabel(localized("Clearing")) }
                    Button(localized("Clear Cache"), action: clearCache).disabled(isClearing)
                }
            }
            if let failure = state.failure {
                InlineNotice(failure, style: .error)
                    .padding(.horizontal, HomebrewPageMetrics.rowHorizontal)
                    .padding(.vertical, HomebrewPageMetrics.rowVertical)
            }
        }
        .task { await model.refreshStorageEstimate() }
        .unneededToolsRemovalDialog(isPresented: $isConfirmingRemoval, count: state.unneededDependencies.count,
                                    noun: model.preferences.noun(for: .formula)) {
            Task { await model.removeUnneededDependencies() }
        }
    }

    /// "667 MB can be freed · cleaned up 3 days ago", "Cleaned up 3 days ago", "Not cleaned up yet", "Cleaning up…".
    private func cleanupDetail(_ state: Housekeeping) -> String {
        if state.isCleaningUp { return String(localized: "Cleaning up…", bundle: #bundle) }
        let last = state.record.lastCleanup.map { Formatters.relativeDateInSentence($0.date) }
        if let bytes = state.reclaimableBytes, bytes > 0 {
            let size = Formatters.byteSize(bytes)
            guard let last else { return String(localized: "\(size) can be freed", bundle: #bundle) }
            return String(localized: "\(size) can be freed · cleaned up \(last)", bundle: #bundle)
        }
        guard let last else { return String(localized: "Not cleaned up yet", bundle: #bundle) }
        return String(localized: "Cleaned up \(last)", bundle: #bundle)
    }

    private var cacheDetail: String {
        if isClearing { return String(localized: "Clearing…", bundle: #bundle) }
        if let clearedAt {
            return String(localized: "Cleared \(Formatters.relativeDateInSentence(clearedAt))", bundle: #bundle)
        }
        return String(localized: "App info and images", bundle: #bundle)
    }

    private func clearCache() {
        isClearing = true
        Task {
            await model.clearCatalogCache()
            isClearing = false
            clearedAt = .now
        }
    }
}

#Preview("Homebrew") {
    NavigationStack {
        HomebrewView()
    }
    .environment(HopperyModel.preview(expertMode: true, taps: true))
    .frame(width: 1100, height: 900)
}

#Preview("Homebrew, dark") {
    NavigationStack {
        HomebrewView()
    }
    .environment(HopperyModel.preview(expertMode: true, taps: true))
    .frame(width: 800, height: 1200)
    .preferredColorScheme(.dark)
}
