//
//  SourcesTable.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// Expert mode's table of every developer source (Homebrew tap), opened from the Homebrew page's "Manage Sources…":
/// filter, sortable columns, Show Apps, Trust… and Remove… (also for several rows). Homebrew's own sources can't be
/// removed and are on the Homebrew page.
public struct SourcesView: View {
    @EnvironmentModel private var model
    @State private var filter = ""
    @State private var sortOrder = [KeyPathComparator(\SourceItem.name)]
    @State private var selection = Set<String>()
    @State private var isAddingSource = false
    @State private var sourceToAdd: OtherMacSource?
    @State private var pendingRemoval: [String] = []
    @State private var pendingTrust: String?
    @State private var removalBlocker: String?
    @State private var working = Set<String>()
    @State private var failure: String?

    public init() {}

    public var body: some View {
        let all = model.taps
        let items = all
            .map(SourceItem.init)
            .filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }
            .sorted(using: sortOrder)

        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Developer Sources") {
                Button("Add Source…") { isAddingSource = true }
                    .pillButton(.neutral, size: .large)
                    .help("Add a Homebrew tap")
            }
            ControlRow {
                EmptyView()
            } trailing: {
                FilterField("Filter", text: $filter)
                    .frame(width: 200)
            }
            .padding(.top, Theme.Spacing.headerGap)
            table(items)
                .padding(.top, Theme.Spacing.headerGap)
                .overlay { emptyState(isEmpty: items.isEmpty, hasSources: !all.isEmpty) }
            let onOtherMacs = model.sourcesOnOtherMacs
            if !onOtherMacs.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("On Your Other Macs")
                        .font(Theme.Typography.rowTitle)
                        .padding(.bottom, Theme.Spacing.xs)
                    ForEach(onOtherMacs) { source in
                        OtherMacSourceRow(source: source) { sourceToAdd = source }
                    }
                }
                .padding(.vertical, Theme.Spacing.m)
            }
            // The count is the table's status bar, like Finder's.
            Divider()
            footer(shown: items.count, total: all.count)
                .padding(.top, Theme.Spacing.s)
        }
        .padding(.horizontal, Theme.Spacing.pageMargin)
        .padding(.top, Theme.Spacing.pageTop)
        .padding(.bottom, Theme.Spacing.xl)
        .navigationTitle("Developer Sources")
        .toolbar(removing: .title)
        // Also picks up a source added in Terminal a moment ago; otherwise the list is read every 15 minutes.
        .task { await model.refreshTaps() }
        .sheet(isPresented: $isAddingSource) { AddSourceSheet() }
        .sheet(item: $sourceToAdd) { AddSourceSheet(address: $0.address) }
        .confirmationDialog(removalTitle, isPresented: Binding(
            get: { !pendingRemoval.isEmpty }, set: { if !$0 { pendingRemoval = [] } }
        )) {
            Button("Remove", role: .destructive) {
                let names = pendingRemoval
                pendingRemoval = []
                run(names) { try await model.removeTap($0) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingRemoval.count == 1 ? "Its apps disappear from Hoppery." : "Their apps disappear from Hoppery.")
        }
        .confirmationDialog("Trust “\(pendingTrust ?? "")”?", isPresented: Binding(
            get: { pendingTrust != nil }, set: { if !$0 { pendingTrust = nil } }
        )) {
            Button("Trust") {
                if let name = pendingTrust { run([name]) { try await model.trustTap($0) } }
                pendingTrust = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nobody reviewed it. Its apps could do anything on your Mac. Trust it only if you know who publishes it.")
        }
        .alert("Can’t Be Removed Yet", isPresented: Binding(
            get: { removalBlocker != nil }, set: { if !$0 { removalBlocker = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(removalBlocker ?? "")
        }
    }

    @ViewBuilder
    private func emptyState(isEmpty: Bool, hasSources: Bool) -> some View {
        if !hasSources {
            ContentUnavailableView {
                Label("No Developer Sources", systemImage: "shippingbox")
            } description: {
                Text("Add one a developer gave you.")
            } actions: {
                Button("Add Source…") { isAddingSource = true }
            }
        } else if isEmpty {
            ContentUnavailableView.search(text: filter)
        }
    }

    private func askToRemove(_ names: [String]) {
        if let blocker = model.tapRemovalBlocker(names) {
            removalBlocker = blocker
        } else {
            pendingRemoval = names
        }
    }

    private func run(_ names: [String], _ work: @escaping @MainActor (String) async throws -> Void) {
        failure = nil
        working.formUnion(names)
        Task {
            for name in names {
                defer { working.remove(name) }
                do {
                    try await work(name)
                } catch {
                    guard !error.isCancellation else { continue }
                    failure = "\(name): \(error.brewMessage)"
                }
            }
        }
    }
}

/// A source as a table row, with values the columns sort by.
nonisolated struct SourceItem: Identifiable, Sendable {
    let tap: HomebrewTap
    /// Formatted once per row, not per draw.
    let lastChangeText: String?
    var id: String { tap.name }
    var name: String { tap.name }
    var casks: Int { tap.caskTokens.count }
    var formulae: Int { tap.formulaNames.count }
    /// Newest first when sorted descending; sources without a date sort as the oldest.
    var lastChangeSortKey: Date { tap.lastChange ?? .distantPast }
    var trustSortKey: Int { tap.isTrusted ? 1 : 0 }

    init(_ tap: HomebrewTap) {
        self.tap = tap
        lastChangeText = tap.lastChange.map { Formatters.relativeDate($0) }
    }
}

#Preview("Developer Sources, none, dark") {
    NavigationStack {
        SourcesView()
    }
    .environment(HopperyModel.preview(expertMode: true))
    .frame(width: 1000, height: 600)
    .preferredColorScheme(.dark)
}
