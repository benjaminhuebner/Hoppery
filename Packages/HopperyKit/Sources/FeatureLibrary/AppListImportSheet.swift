//
//  AppListImportSheet.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// A checklist of another Mac's apps, from a saved list (`AppListTransfer`) or from iCloud (`MacAppList`). Install
/// hands the chosen apps to `HopperyModel.installFromList`, asking first when they need a developer's source added;
/// the sheet stays open while they install.
public struct AppListImportSheet: View {
    let opened: AppListTransfer.OpenedList

    @EnvironmentModel private var model
    @Environment(\.dismiss) private var dismiss

    /// Rows that were unchecked. Everything else that can be installed counts as chosen, so a row that becomes
    /// installable later (its package manager arrived) starts checked like the others.
    @State private var deselected: Set<String> = []
    /// Rows handed to the model; they show their install instead of a checkbox choice.
    @State private var started: Set<String> = []
    @State private var isStarting = false
    @State private var confirmation: Confirmation?
    @State private var failures: [String] = []
    @State private var macToRemove: MacAppList?

    /// Rows shown before the list scrolls.
    private static let visibleRows: CGFloat = 7
    private static let rowHeight: CGFloat = 48

    public init(opened: AppListTransfer.OpenedList) {
        self.opened = opened
    }

    public var body: some View {
        let plan = model.appListPlan(opened.list)
        let chosen = plan.filter(isChosen)

        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            header(plan)
            listArea(plan)
            notes(plan)
            footer(plan: plan, chosen: chosen)
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 560)
        .background(Color.brewSurfaceRaised)
        .tint(.brewGold)
        // On the sheet itself: a prompt on the window underneath couldn't be answered while the sheet is up.
        .blockerPrompt()
        .alert(
            confirmation?.title ?? "",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { confirmation in
            Button(localized("Add and Install")) { start(confirmation.items) }
                .keyboardShortcut(.defaultAction)
            Button(localized("Cancel"), role: .cancel) {}
        } message: { confirmation in
            Text(confirmation.message)
        }
        .cloudListRemovalAlert(for: $macToRemove) { dismiss() }
    }

    // MARK: Parts

    private func header(_ plan: [AppListPlanItem]) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.l) {
            if let mac = opened.cloudMac {
                MacDeviceIconView(name: mac.name, size: 56)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(for: .hopperyAppList))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(opened.cloudMac.map { String(localized: "Install Apps from \($0.name)", bundle: #bundle) }
                     ?? String(localized: "Install Apps from Your Other Mac", bundle: #bundle))
                    .panelTitle()
                    .fixedSize(horizontal: false, vertical: true)
                Text(summary(plan))
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewTextSecondary)
                    .lineSpacing(Theme.Typography.bodyLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func listArea(_ plan: [AppListPlanItem]) -> some View {
        if model.isReadyForAppList {
            let byKind = Dictionary(grouping: plan, by: \.listedKind)
            let showsHeadings = byKind.count > 1
            let lineCount = CGFloat(plan.count) + (showsHeadings ? 1.2 : 0)
            VStack(spacing: 0) {
                selectAllRow(plan)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(PackageKind.allCases, id: \.self) { kind in
                            if let items = byKind[kind] {
                                if showsHeadings { SectionLabel(model.preferences.noun(for: kind).pluralTitle) }
                                rows(sorted(items))
                            }
                        }
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(lineCount, Self.visibleRows) * Self.rowHeight + Theme.Spacing.s)
            }
            .cardChrome()
        } else if case .failed(let message) = model.catalogPhase {
            ErrorStateView(title: String(localized: "Couldn’t Load Apps", bundle: #bundle), message: message) {
                await model.refreshCatalog(policy: .reload)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
            .cardChrome()
        } else {
            LoadingStateView(String(localized: "Loading the apps on this list", bundle: #bundle),
                             layout: .list(rows: 4))
                .padding(Theme.Spacing.l)
                .frame(height: 4 * Self.rowHeight + Theme.Spacing.s, alignment: .top)
                .clipped()
                .cardChrome()
        }
    }

    private func rows(_ items: [AppListPlanItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            ListRow(
                item: item,
                isSelected: choice(item),
                wasStarted: started.contains(item.id),
                showsDivider: index > 0
            )
        }
    }

    private func selectAllRow(_ plan: [AppListPlanItem]) -> some View {
        let choosable = plan.filter { $0.status.isSelectable && !started.contains($0.id) }
        let chosen = choosable.filter(isChosen)
        return HStack(spacing: Theme.Spacing.m) {
            Toggle(sources: choosable.map(choice), isOn: \.self) {
                Text("Select All", bundle: #bundle)
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewTextPrimary)
            }
            .toggleStyle(.checkbox)
            .disabled(choosable.isEmpty)
            Spacer(minLength: Theme.Spacing.m)
            Text("\(Formatters.count(chosen.count)) of \(Formatters.count(choosable.count)) selected", bundle: #bundle)
                .secondaryText()
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(chosen.count)))
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 44)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.brewHairline)
                .frame(height: 1)
        }
    }

    /// What can be fixed right here: a missing package manager, command line tools outside expert mode, and what
    /// couldn't start.
    @ViewBuilder
    private func notes(_ plan: [AppListPlanItem]) -> some View {
        let missing = Self.missingManagers(plan)
        let needsExpertMode = plan.contains { $0.status == .needsExpertMode }
        if !missing.isEmpty || needsExpertMode || !failures.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                ForEach(missing, id: \.self) { kind in
                    ManagerNote(kind: kind)
                }
                if needsExpertMode {
                    NoteLine(text: String(localized: "Command line tools are part of expert mode.", bundle: #bundle),
                             systemImage: "terminal") {
                        Button(localized("Turn On Expert Mode")) { model.setExpertMode(true) }
                            .pillButton(.neutral)
                    }
                }
                ForEach(failures, id: \.self) { failure in
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewDanger)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func footer(plan: [AppListPlanItem], chosen: [AppListPlanItem]) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            if let mac = opened.cloudMac {
                Button(localized("Remove from iCloud…")) { macToRemove = mac }
                    .buttonStyle(.brewText(.secondary))
                    .help(localized("Remove this list from iCloud, for example after you’ve sold that Mac"))
            }
            if isStarting {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, Theme.Spacing.s)
                    .accessibilityLabel(localized("Starting the installs"))
            }
            Spacer()
            if chosen.isEmpty, !started.isEmpty || plan.allSatisfy({ $0.status == .installed }) {
                Button(localized("Done")) { dismiss() }
                    .pillButton(.primary, size: .large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(started.isEmpty ? localized("Cancel") : localized("Done"), role: .cancel) { dismiss() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                Button(installTitle(chosen)) { install(chosen) }
                    .pillButton(.primary, size: .large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty || isStarting || !model.isReadyForAppList)
            }
        }
    }

    // MARK: Actions

    private func install(_ chosen: [AppListPlanItem]) {
        guard !chosen.isEmpty else { return }
        if chosen.contains(where: \.needsAdding) {
            confirmation = Confirmation(items: chosen, namesTaps: model.preferences.expertMode)
        } else {
            start(chosen)
        }
    }

    private func start(_ chosen: [AppListPlanItem]) {
        isStarting = true
        started.formUnion(chosen.map(\.id))
        Task {
            let result = await model.installFromList(chosen, taps: opened.list.taps)
            failures += result.failures
            // An app whose source couldn't be added can be chosen again.
            started.subtract(model.appListPlan(opened.list).filter(\.needsAdding).map(\.id))
            isStarting = false
        }
    }

    // MARK: Rules and wording

    private func isChosen(_ item: AppListPlanItem) -> Bool {
        item.status.isSelectable && !deselected.contains(item.id) && !started.contains(item.id)
    }

    private func choice(_ item: AppListPlanItem) -> Binding<Bool> {
        Binding(
            get: { isChosen(item) },
            set: { on in if on { deselected.remove(item.id) } else { deselected.insert(item.id) } }
        )
    }

    /// Rows that can be chosen first, then the rest, each A–Z. A row started here keeps its place when it turns into
    /// "Installed".
    private func sorted(_ items: [AppListPlanItem]) -> [AppListPlanItem] {
        func choosable(_ item: AppListPlanItem) -> Bool {
            item.status.isSelectable || started.contains(item.id)
        }
        return items.sorted { lhs, rhs in
            let left = choosable(lhs), right = choosable(rhs)
            if left != right { return left }
            return HopperyModel.sortKey(lhs.name) < HopperyModel.sortKey(rhs.name)
        }
    }

    private func summary(_ plan: [AppListPlanItem]) -> String {
        let isAllInstalled = model.isReadyForAppList && plan.allSatisfy { $0.status == .installed }
        if let mac = opened.cloudMac {
            let updated = Formatters.relativeDateInSentence(mac.updatedAt)
            guard model.isReadyForAppList else {
                return String(localized: "Its list was updated \(updated).", bundle: #bundle)
            }
            if isAllInstalled {
                return started.isEmpty
                    ? String(localized: "Everything on \(mac.name) is already on this Mac.", bundle: #bundle)
                    : String(localized: "Everything on \(mac.name) is on this Mac now.", bundle: #bundle)
            }
            return String(localized: "Choose the apps you want on this Mac. Its list was updated \(updated).",
                          bundle: #bundle)
        }
        if isAllInstalled {
            return started.isEmpty
                ? String(localized: "Everything on this list is already on this Mac.", bundle: #bundle)
                : String(localized: "Everything on this list is on this Mac now.", bundle: #bundle)
        }
        return String(localized: "Choose the apps you want on this Mac.", bundle: #bundle)
    }

    private func installTitle(_ chosen: [AppListPlanItem]) -> String {
        guard !chosen.isEmpty else { return String(localized: "Install", bundle: #bundle) }
        let nouns = PackageKind.allCases
            .filter { kind in chosen.contains { $0.listedKind == kind } }
            .map(model.preferences.noun(for:))
        if nouns.count == 1 {
            return String(localized: "Install \(nouns[0].titleCount(chosen.count))", bundle: #bundle)
        }
        let kinds = nouns.map(\.pluralTitle).sentenceList
        return String(localized: "Install \(Formatters.count(chosen.count)) \(kinds)", bundle: #bundle)
    }

    private static func missingManagers(_ plan: [AppListPlanItem]) -> [SourceKind] {
        let kinds = Set(plan.compactMap { item -> SourceKind? in
            if case .needsManager(let kind) = item.status { return kind }
            return nil
        })
        return [SourceKind.homebrew, .zerobrew].filter(kinds.contains)
    }
}

// MARK: - Confirmation

/// The question Install asks before it adds the taps the chosen apps come from.
private struct Confirmation: Identifiable {
    let id = UUID()
    /// Everything chosen; the ones that need a tap are named in the question.
    let items: [AppListPlanItem]
    /// Expert mode says "tap"; otherwise "developer’s source".
    let namesTaps: Bool

    private var taps: [(tap: String, names: [String])] {
        var order: [String] = []
        var names: [String: [String]] = [:]
        for item in items {
            guard case .needsTap(let tap) = item.status else { continue }
            if names[tap] == nil { order.append(tap) }
            names[tap, default: []].append(item.name)
        }
        return order.map { ($0, names[$0] ?? []) }
    }

    var title: String {
        let taps = taps
        return taps.count == 1
            ? String(localized: "Add and Trust “\(taps[0].tap)”?", bundle: #bundle)
            : String(localized: "Add and Trust \(taps.count) Sources?", bundle: #bundle)
    }

    var message: String {
        taps.map { tap in
            let names = tap.names.sentenceList
            return switch (namesTaps, tap.names.count == 1) {
            case (true, true):
                String(localized: "\(names) comes from \(tap.tap), a tap nobody reviewed. Adding it also marks it as trusted, so Hoppery can install anything from it.", bundle: #bundle)
            case (true, false):
                String(localized: "\(names) come from \(tap.tap), a tap nobody reviewed. Adding it also marks it as trusted, so Hoppery can install anything from it.", bundle: #bundle)
            case (false, true):
                String(localized: "\(names) comes from \(tap.tap), a developer’s source nobody reviewed. Adding it also marks it as trusted, so Hoppery can install anything from it.", bundle: #bundle)
            case (false, false):
                String(localized: "\(names) come from \(tap.tap), a developer’s source nobody reviewed. Adding it also marks it as trusted, so Hoppery can install anything from it.", bundle: #bundle)
            }
        }
        .joined(separator: "\n\n")
    }
}

// MARK: - Rows

private struct ListRow: View {
    let item: AppListPlanItem
    @Binding var isSelected: Bool
    let wasStarted: Bool
    let showsDivider: Bool

    @EnvironmentModel private var model

    private static let iconSize: CGFloat = 32
    private static let checkboxWidth: CGFloat = 18
    /// Where the name starts; the hairline between rows starts there.
    private static let textInset = Theme.Spacing.m + checkboxWidth + Theme.Spacing.m + iconSize + Theme.Spacing.m

    var body: some View {
        let app = model.app(item.appID)
        let showsInstall = (wasStarted || item.status == .installing) && app != nil && !item.needsAdding

        HStack(spacing: Theme.Spacing.m) {
            Toggle(isOn: checkbox(showsInstall: showsInstall)) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: Self.checkboxWidth)
                .disabled(!item.status.isSelectable || wasStarted)
                .accessibilityLabel(item.name)

            HStack(spacing: Theme.Spacing.m) {
                icon(app)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .rowTitle()
                        .lineLimit(1)
                    if let failure {
                        Text("Couldn’t install: \(failure)", bundle: #bundle)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.brewDanger)
                            .lineLimit(1)
                            .help(failure)
                    } else {
                        Text(detail(app))
                            .secondaryText()
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            // A click on the name flips the row like a checkbox label; not on the whole row, where the checkbox and
            // the Get button handle their own clicks.
            .onTapGesture {
                if item.status.isSelectable, !wasStarted { isSelected.toggle() }
            }

            if showsInstall, let app {
                GetButton(app: app)
            } else if let status = statusText {
                Text(status)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.brewTextSecondary)
                    .lineLimit(1)
                    .help(statusHelp ?? "")
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 48)
        .overlay(alignment: .top) {
            if showsDivider {
                Rectangle()
                    .fill(.brewHairline)
                    .frame(height: 1)
                    .padding(.leading, Self.textInset)
            }
        }
    }

    /// Why an install started from this sheet failed, while the app is still missing.
    private var failure: String? {
        guard wasStarted, item.status != .installed,
              let last = model.operations.last(where: { $0.appID == item.appID }) else { return nil }
        return last.failureMessage
    }

    /// Installed and installing rows show a check that can't be changed; rows that can't be chosen an empty one.
    private func checkbox(showsInstall: Bool) -> Binding<Bool> {
        if item.status == .installed || showsInstall { return .constant(true) }
        if !item.status.isSelectable || wasStarted { return .constant(false) }
        return $isSelected
    }

    @ViewBuilder
    private func icon(_ app: CatalogApp?) -> some View {
        if let app {
            AppIconView(app: app, size: Self.iconSize)
        } else {
            AppIconView(request: ArtworkRequest(appID: item.appID, name: item.name, hasCaskFlowIcon: false),
                        isCommandLine: item.isCommandLine, size: Self.iconSize)
        }
    }

    private func detail(_ app: CatalogApp?) -> String {
        switch item.status {
        case .needsTap(let tap):
            return model.preferences.expertMode
                ? String(localized: "From \(tap)", bundle: #bundle)
                : String(localized: "From a developer’s source", bundle: #bundle)
        default:
            return app?.displaySubtitle ?? model.preferences.noun(for: item.listedKind).title
        }
    }

    private var statusText: String? {
        switch item.status {
        case .available, .needsTap: nil
        case .installed:
            String(localized: "Installed (outcome)", defaultValue: "Installed", bundle: #bundle,
                   comment: "What happened to one app or tool; not the Installed page.")
        case .installing: String(localized: "Installing…", bundle: #bundle)
        case .checking: String(localized: "Checking…", bundle: #bundle)
        case .needsManager(let kind): String(localized: "Needs \(kind.displayName)", bundle: #bundle)
        case .needsExpertMode: String(localized: "Expert mode only", bundle: #bundle)
        case .notAvailable, .notInHoppery: String(localized: "Not available", bundle: #bundle)
        }
    }

    private var statusHelp: String? {
        switch item.status {
        case .needsManager(let kind):
            // Expert mode has no Sources pane in Settings: the managers are on the Homebrew page.
            model.preferences.expertMode
                ? String(localized: "This needs \(kind.displayName). Install it below, or on the Homebrew page.",
                         bundle: #bundle)
                : String(localized: "This needs \(kind.displayName). Install it below, or in Settings → Sources.",
                         bundle: #bundle)
        case .needsExpertMode:
            String(localized: "Command line tools are part of expert mode. Turn it on to install this one.",
                   bundle: #bundle)
        case .notAvailable: String(localized: "None of the sources on this Mac can install it.", bundle: #bundle)
        case .notInHoppery: String(localized: "None of Hoppery’s sources offers it.", bundle: #bundle)
        default: nil
        }
    }
}

private extension AppListPlanItem {
    /// Its tap isn't on this Mac yet.
    var needsAdding: Bool {
        if case .needsTap = status { return true }
        return false
    }
}

private struct SectionLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .groupLabel()
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A note with, at the trailing edge, what fixes it.
private struct NoteLine<Action: View>: View {
    let text: String
    let systemImage: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Label(text, systemImage: systemImage)
                .font(Theme.Typography.body)
                .foregroundStyle(.brewTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: Theme.Spacing.m)
            action
                .fixedSize()
        }
    }
}

/// A package manager the list needs that isn't on this Mac, with a button that installs it.
private struct ManagerNote: View {
    let kind: SourceKind

    @EnvironmentModel private var model

    var body: some View {
        let installing = model.activeOperations.contains { $0.kind == .bootstrap && $0.sourceID == kind.sourceID }
        NoteLine(text: String(localized: "Some apps on this list need \(kind.displayName).", bundle: #bundle),
                 systemImage: "shippingbox") {
            Button(installing ? localized("Installing \(kind.displayName)…")
                              : localized("Install \(kind.displayName)")) {
                model.installManager(kind)
            }
            .pillButton(.neutral)
            .disabled(installing)
        }
    }
}

#Preview("Install from a list") {
    let model = HopperyModel.preview()
    let list = AppList(parsing: """
        tap "openai/tools"
        brew "jq"
        brew "ripgrep"
        cask "firefox"
        cask "raycast"
        cask "obsidian"
        cask "maccy"
        cask "not-a-real-app"
        cask "openai/tools/openai"
        """)
    return AppListImportSheet(opened: AppListTransfer.OpenedList(list: list, name: "My Apps from Alex’s MacBook Pro"))
        .environment(model)
}
