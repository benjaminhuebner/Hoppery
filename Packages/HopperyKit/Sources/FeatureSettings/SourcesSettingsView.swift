//
//  SourcesSettingsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Settings → Sources outside expert mode: the package managers in priority order (`SourceRow`), then the
/// developers' sources (`TapRow`) and those only other Macs have (`OtherMacSourceRow`).
struct SourcesSettingsView: View {
    @EnvironmentModel private var model
    @State private var isAddingSource = false
    @State private var sourceToAdd: OtherMacSource?

    var body: some View {
        Form {
            Section {
                sourceRows
            }

            Section {
                let taps = model.listedTaps
                let onOtherMacs = model.sourcesOnOtherMacs
                if taps.isEmpty, onOtherMacs.isEmpty {
                    Text("None yet. A developer can give you one, like acme/apps.")
                        .foregroundStyle(.brewTextSecondary)
                } else {
                    ForEach(taps) { tap in
                        TapRow(tap: tap)
                    }
                    ForEach(onOtherMacs) { source in
                        OtherMacSourceRow(source: source) { sourceToAdd = source }
                    }
                }
                HStack {
                    Spacer()
                    Button("Add Source…") { isAddingSource = true }
                        .help("Add a source a developer gave you")
                }
            } header: {
                Text("Developer Sources")
            } footer: {
                Text("Add sources only from developers you trust.")
                    .captionText()
            }
        }
        .formStyle(.grouped)
        // Only the managers' `ForEach` is `.reorderable()`; the developers' sources have no order.
        .modifier(SourceReorderContainer(model: model))
        // Also picks up a source added in Terminal a moment ago.
        .task { await model.refreshTaps() }
        .sheet(isPresented: $isAddingSource) {
            AddSourceSheet()
        }
        .sheet(item: $sourceToAdd) { source in
            AddSourceSheet(address: source.address)
        }
    }

    /// Drag to reorder: the reorder container on macOS 27, row drag and drop on macOS 26 (a grouped `Form` isn't
    /// table-backed, so `onMove` doesn't apply).
    @ViewBuilder
    private var sourceRows: some View {
        let shown = model.shownSources
        let positions = Dictionary(shown.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { first, _ in first })
        let count = shown.count
        let rows = ForEach(shown) { source in
            SourceRow(source: source, position: positions[source.id] ?? 1, count: count)
                .modifier(LegacySourceDragReordering(sourceID: source.id, model: model))
        }
        if #available(macOS 27, *) {
            rows.reorderable()
        } else {
            rows
        }
    }
}

// MARK: - Sources of the other Macs

/// A developer's source another Mac has and this one doesn't; Add… opens Add Source with it filled in.
struct OtherMacSourceRow: View {
    let source: OtherMacSource
    let add: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "icloud")
                .font(.system(size: 15))
                .foregroundStyle(.brewTextSecondary)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(verbatim: source.name)
                    .lineLimit(1)
                Text("On \(source.macName), not on this Mac")
                    .captionText()
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Spacing.s)
            Button("Add…", action: add)
                .controlSize(.small)
                .help("Add \(source.name) to this Mac")
                .accessibilityLabel("Add \(source.name)")
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }
}

// MARK: - Drag to reorder

private enum SourceReordering {
    /// Moves the sources with `ids` so they sit before `beforeID` (or at the end when nil).
    static func move(_ ids: [SourceID], before beforeID: SourceID?, in model: HopperyModel) {
        let current = model.sources.map(\.id)
        let offsets = IndexSet(ids.compactMap { current.firstIndex(of: $0) })
        guard !offsets.isEmpty else { return }
        let destination = beforeID.flatMap { current.firstIndex(of: $0) } ?? current.count
        model.moveSource(fromOffsets: offsets, toOffset: destination)
    }

    /// Drop of `draggedID` onto the row of `targetID`: the dragged source takes the target's place.
    static func drop(_ draggedID: SourceID, onto targetID: SourceID, in model: HopperyModel) -> Bool {
        let current = model.sources.map(\.id)
        guard let from = current.firstIndex(of: draggedID), let to = current.firstIndex(of: targetID),
              from != to else { return false }
        model.moveSource(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        return true
    }
}

// MARK: - Previews

#Preview("Sources") {
    SourcesSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview(taps: true))
}

#Preview("Sources, first launch") {
    SourcesSettingsView()
        .settingsPane()
        .environment(HopperyModel.previewFirstLaunch())
}

#Preview("Sources, dark") {
    SourcesSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview(taps: true))
        .preferredColorScheme(.dark)
}
