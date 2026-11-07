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
            Button("Add and Install") { start(confirmation.items) }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(confirmation.message)
        }
        .cloudListRemovalAlert(for: $macToRemove) { dismiss() }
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
            ErrorStateView(title: "Couldn’t Load Apps", message: message) {
                await model.refreshCatalog(policy: .reload)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
            .cardChrome()
        } else {
            LoadingStateView("Loading the apps on this list", layout: .list(rows: 4))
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

    private func footer(plan: [AppListPlanItem], chosen: [AppListPlanItem]) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            if let mac = opened.cloudMac {
                Button("Remove from iCloud…") { macToRemove = mac }
                    .buttonStyle(.brewText(.secondary))
                    .help("Remove this Mac’s list from iCloud, for example after you sold it")
            }
            if isStarting {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, Theme.Spacing.s)
                    .accessibilityLabel("Starting the installs")
            }
            Spacer()
            if chosen.isEmpty, !started.isEmpty || plan.allSatisfy({ $0.status == .installed }) {
                Button("Done") { dismiss() }
                    .pillButton(.primary, size: .large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(started.isEmpty ? "Cancel" : "Done", role: .cancel) { dismiss() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                Button(installTitle(chosen)) { install(chosen) }
                    .pillButton(.primary, size: .large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty || isStarting || !model.isReadyForAppList)
            }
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

    private func summary(_ plan: [AppListPlanItem]) -> String {
        let isAllInstalled = model.isReadyForAppList && plan.allSatisfy { $0.status == .installed }
        if let mac = opened.cloudMac {
            let updated = Formatters.relativeDateInSentence(mac.updatedAt)
            guard model.isReadyForAppList else { return "Its list was updated \(updated)." }
            if isAllInstalled {
                return started.isEmpty ? "Everything on \(mac.name) is already on this Mac."
                    : "Everything on \(mac.name) is on this Mac now."
            }
            return "Choose the apps you want on this Mac. Its list was updated \(updated)."
        }
        if isAllInstalled {
            return started.isEmpty ? "Everything on this list is already on this Mac."
                : "Everything on this list is on this Mac now."
        }
        return "Choose the apps you want on this Mac."
    }

    private func installTitle(_ chosen: [AppListPlanItem]) -> String {
        guard !chosen.isEmpty else { return "Install" }
        let nouns = PackageKind.allCases
            .filter { kind in chosen.contains { $0.listedKind == kind } }
            .map(model.preferences.noun(for:))
        if nouns.count == 1 { return "Install \(nouns[0].titleCount(chosen.count))" }
        return "Install \(Formatters.count(chosen.count)) \(nouns.map(\.pluralTitle).joined(separator: " and "))"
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
        return taps.count == 1 ? "Add and Trust “\(taps[0].tap)”?" : "Add and Trust \(taps.count) Sources?"
    }

    var message: String {
        let what = namesTaps ? "a tap nobody reviewed" : "a developer’s source nobody reviewed"
        return taps.map { tap in
            "\(tap.names.englishList) \(tap.names.count == 1 ? "comes" : "come") from \(tap.tap), \(what). Adding it also trusts it, so Hoppery can install anything from it."
        }
        .joined(separator: "\n\n")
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
