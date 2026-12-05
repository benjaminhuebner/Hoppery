//
//  UninstallConfirmation.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// What to uninstall, for `.sheet(item:)`.
public struct UninstallRequest: Identifiable {
    public let id = UUID()
    public let appIDs: [AppID]

    public init(appIDs: [AppID]) {
        self.appIDs = appIDs
    }
}

/// Confirms removing one or more apps, with the product page's uninstall choices: "Also move app data to the Trash"
/// scans each app's leftovers, and the items its package lists start checked. Command line tools get a plain
/// confirmation.
public struct UninstallConfirmation: View {
    let appIDs: [AppID]

    public init(appIDs: [AppID]) {
        self.appIDs = appIDs
    }

    @EnvironmentModel private var model
    @Environment(\.dismiss) private var dismiss

    @State private var removeData: Bool?
    @State private var scan: Scan = .idle
    @State private var selection: Set<LeftoverItem.ID> = []
    @State private var showsItems = false

    public var body: some View {
        let apps = appIDs.compactMap { model.app($0) }
        let removable = apps.filter { model.activeOperation(for: $0.id) == nil && model.canUninstall($0.id) }
        let offersData = removable.contains { !model.uninstallsAsCommandLineTool($0) }
        let wantsData = (removeData ?? model.preferences.removeDataByDefault) && offersData

        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                IconStack(apps: removable.isEmpty ? apps : removable)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title(removable.isEmpty ? apps : removable))
                        .panelTitle()
                        .fixedSize(horizontal: false, vertical: true)
                    Text(explanation(removable))
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextSecondary)
                        .lineSpacing(Theme.Typography.bodyLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if offersData {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    Toggle(isOn: Binding(
                        get: { wantsData },
                        set: { value in withBrewAnimation(Theme.Motion.smooth) { removeData = value } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Also move app data to the Trash", bundle: #bundle)
                                .font(Theme.Typography.body)
                                .foregroundStyle(.brewTextPrimary)
                            Text("Settings and caches it keeps on your Mac.", bundle: #bundle)
                                .secondaryText()
                        }
                    }
                    .toggleStyle(.checkbox)

                    if wantsData {
                        DataSummary(scan: scan, apps: removable, selection: $selection, showsItems: $showsItems)
                            .padding(.leading, 20)
                            .transition(.opacity)
                    }
                }
            }

            if model.preferences.expertMode, removable.count == 1, let app = removable.first,
               let command = model.commandPreview(usesPackageCleanup(app, wantsData: wantsData) ? .uninstallRemovingData
                                                  : .uninstall, for: app.id) {
                Text(verbatim: "$ \(command)")
                    .font(Theme.Typography.console)
                    .foregroundStyle(.brewTextSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Theme.Spacing.s) {
                Spacer()
                Button(localized("Cancel"), role: .cancel) { dismiss() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                // Never the default button: Return must not remove an app.
                Button(localized("Uninstall"), role: .destructive) { uninstall(removable, wantsData: wantsData) }
                    .pillButton(.destructive, size: .large)
                    .disabled(removable.isEmpty || (wantsData && !scan.isDone))
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .tint(.brewGold)
        .task(id: wantsData) {
            guard wantsData else { return }
            await scanIfNeeded(removable.filter { !model.uninstallsAsCommandLineTool($0) })
        }
    }

    // MARK: Wording

    private func title(_ apps: [CatalogApp]) -> String {
        apps.count == 1
            ? String(localized: "Uninstall \(apps[0].name)?", bundle: #bundle)
            : String(localized: "Uninstall \(apps.count) Apps?", bundle: #bundle)
    }

    private func explanation(_ apps: [CatalogApp]) -> String {
        guard !apps.isEmpty else { return String(localized: "These apps aren’t installed anymore.", bundle: #bundle) }
        if apps.count > 1 {
            let names = apps.map(\.name).sentenceList
            return String(localized: "\(names) will be removed from your Mac.", bundle: #bundle)
        }
        let app = apps[0]
        if let installed = model.installedPackage(for: app.id) {
            let sentence = model.removalSentence(for: app, installed: installed)
            guard model.uninstallsAsCommandLineTool(app) else { return sentence }
            let others = String(localized: "Other tools that depend on it may stop working.", bundle: #bundle)
            return sentence + " " + others
        }
        return String(localized: "\(app.name) was installed without Hoppery. It will be moved to the Trash.",
                      bundle: #bundle)
    }

    // MARK: Rules

    private func usesPackageCleanup(_ app: CatalogApp, wantsData: Bool) -> Bool {
        model.usesPackageCleanup(for: app, removingData: wantsData, scan: scan.results?[app.id], selection: selection)
    }

    private func scanIfNeeded(_ apps: [CatalogApp]) async {
        if scan.isDone { return }
        scan = .scanning
        var results: [AppID: AppDataScan] = [:]
        for app in apps {
            let result = await model.scanLeftovers(for: app)
            guard !Task.isCancelled else { return }
            results[app.id] = result
        }
        selection = Set(results.values.flatMap(\.owned))
        withBrewAnimation(Theme.Motion.fade) { scan = .done(results) }
    }

    private func uninstall(_ apps: [CatalogApp], wantsData: Bool) {
        var failed: [String] = []
        for app in apps {
            var leftovers: [LeftoverItem] = []
            if wantsData, !model.uninstallsAsCommandLineTool(app), let result = scan.results?[app.id] {
                leftovers = result.selected(selection)
            }
            let cleanup = usesPackageCleanup(app, wantsData: wantsData)
            // nil while a blocked package manager's question is up isn't a failure: the removal runs once it's
            // answered.
            if model.uninstall(app.id, removeData: cleanup, leftovers: leftovers) == nil,
               model.blockerRequest == nil {
                failed.append(app.name)
            }
        }
        if !failed.isEmpty {
            let names = failed.sentenceList
            let message = failed.count == 1
                ? String(localized: "\(names) isn’t installed anymore", bundle: #bundle)
                : String(localized: "\(names) aren’t installed anymore", bundle: #bundle)
            model.showBanner(message, kind: .info)
        }
        dismiss()
    }
}

private enum Scan {
    case idle
    case scanning
    case done([AppID: AppDataScan])

    var results: [AppID: AppDataScan]? {
        if case .done(let results) = self { return results }
        return nil
    }

    var isDone: Bool { results != nil }
}

// MARK: - Views

/// The first app's icon, or up to three overlapping icons for several apps.
private struct IconStack: View {
    let apps: [CatalogApp]

    var body: some View {
        if apps.count <= 1, let app = apps.first {
            AppIconView(app: app, size: 56)
        } else {
            let shown = Array(apps.prefix(3))
            ZStack(alignment: .topLeading) {
                ForEach(shown) { app in
                    let index = shown.firstIndex { $0.id == app.id } ?? 0
                    AppIconView(app: app, size: 40)
                        .offset(x: CGFloat(index) * 10, y: CGFloat(index) * 8)
                        .zIndex(Double(3 - index))
                }
            }
            .frame(width: 60, height: 56, alignment: .topLeading)
        }
    }
}

/// What "Also move app data" would remove: a summary, and the items with checkboxes behind "Show Items".
private struct DataSummary: View {
    let scan: Scan
    let apps: [CatalogApp]
    @Binding var selection: Set<LeftoverItem.ID>
    @Binding var showsItems: Bool

    var body: some View {
        switch scan {
        case .idle, .scanning:
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.small)
                Text("Looking for app data…", bundle: #bundle).secondaryText()
            }
            .frame(minHeight: 20)
        case .done(let results):
            let items = apps.flatMap { results[$0.id]?.items ?? [] }
            if items.isEmpty {
                Text("No app data found. Only the app is removed.", bundle: #bundle)
                    .secondaryText()
            } else {
                let chosen = items.filter { selection.contains($0.id) }
                let size = chosen.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    HStack(spacing: Theme.Spacing.m) {
                        Text(summary(count: chosen.count, of: items.count, size: size))
                            .secondaryText()
                            .monospacedDigit()
                        Spacer(minLength: Theme.Spacing.s)
                        Button(showsItems ? localized("Hide Items") : localized("Show Items")) {
                            withBrewAnimation(Theme.Motion.smooth) { showsItems.toggle() }
                        }
                        .buttonStyle(.brewText)
                    }
                    if showsItems {
                        ItemList(apps: apps, results: results, selection: $selection)
                            .transition(.opacity)
                    }
                }
            }
        }
    }

    private func summary(count: Int, of total: Int, size: Int64) -> String {
        let selected = if count == total {
            String(localized: "\(count) items selected", bundle: #bundle)
        } else if total == 1 {
            String(localized: "\(count) of 1 item selected", bundle: #bundle)
        } else {
            String(localized: "\(count) of \(total) items selected", bundle: #bundle)
        }
        return size > 0 ? "\(selected) · \(Formatters.byteSize(size))" : selected
    }
}

private struct ItemList: View {
    let apps: [CatalogApp]
    let results: [AppID: AppDataScan]
    @Binding var selection: Set<LeftoverItem.ID>

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(apps) { app in
                    if let result = results[app.id], !result.items.isEmpty {
                        if apps.count > 1 {
                            Text(app.name)
                                .groupLabel()
                                .padding(.top, Theme.Spacing.xs)
                        }
                        ForEach(result.items) { item in
                            ItemRow(item: item, appName: app.name, isUnclear: result.unclear.contains(item.id),
                                    selection: $selection)
                        }
                    }
                }
            }
            .padding(Theme.Spacing.m)
        }
        .frame(maxHeight: 200)
        .fixedSize(horizontal: false, vertical: true)
        .background(.brewFill, in: .rect(cornerRadius: Theme.Radius.image, style: .continuous))
    }
}

private struct ItemRow: View {
    let item: LeftoverItem
    let appName: String
    let isUnclear: Bool
    @Binding var selection: Set<LeftoverItem.ID>

    var body: some View {
        Toggle(isOn: Binding(
            get: { selection.contains(item.id) },
            set: { if $0 { selection.insert(item.id) } else { selection.remove(item.id) } }
        )) {
            HStack(spacing: Theme.Spacing.s) {
                Text(Formatters.abbreviatedPath(item.url))
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.brewTextPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Theme.Spacing.s)
                if let size = item.sizeBytes, size > 0 {
                    Text(Formatters.byteSize(size))
                        .secondaryText()
                        .monospacedDigit()
                }
            }
        }
        .toggleStyle(.checkbox)
        .help(isUnclear
              ? String(localized: "May not belong to \(appName). \(item.url.path)", bundle: #bundle)
              : item.url.path)
    }
}

// MARK: - Previews

#Preview("Uninstall one app") {
    let model = HopperyModel.preview()
    model.preferences.removeDataByDefault = true
    return BrewPreviewPair(padding: 0) {
        UninstallConfirmation(appIDs: [.cask("firefox")])
    }
    .environment(model)
    .frame(width: 1040, height: 420)
}

#Preview("Uninstall several apps") {
    BrewPreviewPair(padding: 0) {
        UninstallConfirmation(appIDs: [.cask("firefox"), .cask("rectangle"), .formula("jq")])
    }
    .environment(HopperyModel.preview(expertMode: true))
    .frame(width: 1040, height: 360)
}
