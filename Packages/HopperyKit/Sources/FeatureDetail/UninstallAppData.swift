//
//  UninstallAppData.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - Scan

/// The read-only search for the app's files, and what it found.
enum LeftoverScan {
    case idle
    case scanning
    case done(AppDataScan, groups: [LeftoverItem.Group])

    var result: AppDataScan? {
        if case .done(let result, _) = self { return result }
        return nil
    }

    var isDone: Bool { result != nil }
}

// MARK: - App data option

/// "Also move app data to the Trash (508 MB)", a line under it (what it means, the scan, how many items are selected,
/// "Show Items"), the grouped checklist on request, and at most one note: the one that matters most for the choice.
struct AppDataOptions: View {
    let appName: String
    @Binding var removeData: Bool
    let scan: LeftoverScan
    @Binding var selection: Set<LeftoverItem.ID>
    @Binding var showsItems: Bool
    /// Set when the package's own cleanup runs too.
    let cleanup: PackageCleanupInfo?
    /// A listed item was unchecked, so the package's own cleanup is skipped.
    let skipsPackageCleanup: Bool

    /// Lines up text under the checkbox's label.
    private static let indent: CGFloat = 20

    var body: some View {
        let items = foundItems
        let selected = items.filter { selection.contains($0.id) }
        let selectedSize = selected.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }

        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Toggle(isOn: $removeData) {
                Text(selectedSize > 0
                     ? "Also move app data to the Trash (\(Formatters.byteSize(selectedSize)))"
                     : "Also move app data to the Trash", bundle: #bundle)
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewTextPrimary)
            }
            .toggleStyle(.checkbox)

            detailLine(items: items, selectedCount: selected.count)
                .padding(.leading, Self.indent)

            if removeData, showsItems, case .done(let result, let groups) = scan, !result.items.isEmpty {
                LeftoverChecklist(items: result.items, groups: groups, unclear: result.unclear, selection: $selection)
                    .padding(.leading, Self.indent)
                    .transition(.opacity)
            }

            if removeData, scan.isDone, let note = note(hasItems: !items.isEmpty) {
                Text(note)
                    .secondaryText()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.indent)
            }
        }
    }

    private var foundItems: [LeftoverItem] { scan.result?.items ?? [] }

    @ViewBuilder
    private func detailLine(items: [LeftoverItem], selectedCount: Int) -> some View {
        if !removeData {
            Text("Settings, caches and other files \(appName) keeps on your Mac.", bundle: #bundle)
                .secondaryText()
                .fixedSize(horizontal: false, vertical: true)
        } else if !scan.isDone {
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.mini)
                Text("Looking for app data…", bundle: #bundle).secondaryText()
            }
            .accessibilityElement(children: .combine)
        } else if items.isEmpty {
            Text("No app data found. Only the app is removed.", bundle: #bundle)
                .secondaryText()
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: Theme.Spacing.m) {
                Text(items.count == 1
                     ? "\(selectedCount) of 1 item selected"
                     : "\(selectedCount) of \(items.count) items selected", bundle: #bundle)
                    .secondaryText()
                    .monospacedDigit()
                Button {
                    withBrewAnimation(Theme.Motion.smooth) { showsItems.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(showsItems ? "Hide Items" : "Show Items", bundle: #bundle)
                        DisclosureChevron(isExpanded: showsItems)
                    }
                }
                .buttonStyle(.brewText)
                Spacer(minLength: 0)
                if showsItems {
                    Button(localized("Select All")) { selection = Set(items.map(\.id)) }
                        .buttonStyle(.brewText(.secondary))
                        .disabled(selectedCount == items.count)
                    Button(localized("Deselect All")) { selection = [] }
                        .buttonStyle(.brewText(.secondary))
                        .disabled(selectedCount == 0)
                }
            }
        }
    }

    /// The one note that matters most: a skipped cleanup, then files deleted permanently, then that the Trash keeps
    /// them.
    private func note(hasItems: Bool) -> String? {
        if skipsPackageCleanup {
            return String(localized: "Only the checked items are moved to the Trash.", bundle: #bundle)
        }
        if hasItems, let cleanup, cleanup.mayDeletePermanently {
            return cleanup.alsoRuns
        }
        if hasItems, showsItems {
            return String(localized: "You can restore them from the Trash.", bundle: #bundle)
        }
        return nil
    }
}

// MARK: - Checklist

/// The found items grouped by kind (Application Support, Caches …) on the fill stage, each with a checkbox.
private struct LeftoverChecklist: View {
    let items: [LeftoverItem]
    let groups: [LeftoverItem.Group]
    /// Listed by the package, but not clearly the app's own.
    let unclear: Set<LeftoverItem.ID>
    @Binding var selection: Set<LeftoverItem.ID>

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    Text(group.kind.title)
                        .groupLabel()
                        .padding(.top, group.id == groups.first?.id ? 0 : 14)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.items) { item in
                        LeftoverRow(item: item, isUnclear: unclear.contains(item.id), isSelected: binding(for: item))
                    }
                }
            }
            .padding(Theme.Spacing.m)
        }
        .frame(height: min(240, CGFloat(items.count * 40 + unclear.count * 14 + groups.count * 28 + 24)))
        .background(.brewFill, in: .rect(cornerRadius: Theme.Radius.image, style: .continuous))
    }

    private func binding(for item: LeftoverItem) -> Binding<Bool> {
        Binding(
            get: { selection.contains(item.id) },
            set: { isOn in
                if isOn { selection.insert(item.id) } else { selection.remove(item.id) }
            }
        )
    }
}

private struct LeftoverRow: View {
    let item: LeftoverItem
    /// Listed by the package, but its name doesn't clearly belong to the app.
    let isUnclear: Bool
    @Binding var isSelected: Bool

    var body: some View {
        Toggle(isOn: $isSelected) {
            HStack(spacing: Theme.Spacing.s) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.url.lastPathComponent)
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextPrimary)
                        .lineLimit(1)
                    Text(Formatters.abbreviatedPath(item.url.deletingLastPathComponent()))
                        .secondaryText()
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isUnclear {
                        Text("Not clearly from this app", bundle: #bundle)
                            .captionText()
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Theme.Spacing.s)
                if item.requiresAdmin {
                    Image(systemName: "lock")
                        .font(.system(size: 11))
                        .foregroundStyle(.brewTextSecondary)
                        .help(localized("Needs your password"))
                        .accessibilityLabel(localized("Needs your password"))
                }
                if let size = item.sizeBytes {
                    Text(Formatters.byteSize(size))
                        .secondaryText()
                        .monospacedDigit()
                }
            }
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, 4)
        .help(Formatters.abbreviatedPath(item.url))
    }
}
