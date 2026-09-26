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
                            Text("Also move app data to the Trash")
                                .font(Theme.Typography.body)
                                .foregroundStyle(.brewTextPrimary)
                            Text("Settings and caches it keeps on your Mac.")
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
                Button("Cancel", role: .cancel) { dismiss() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                // Never the default button: Return must not remove an app.
                Button("Uninstall", role: .destructive) { uninstall(removable, wantsData: wantsData) }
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
        apps.count == 1 ? "Uninstall \(apps[0].name)?" : "Uninstall \(apps.count) Apps?"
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
              ? "Maybe not \(appName)’s own. \(item.url.path)"
              : item.url.path)
    }
}

#Preview("Uninstall several apps") {
    BrewPreviewPair(padding: 0) {
        UninstallConfirmation(appIDs: [.cask("firefox"), .cask("rectangle"), .formula("jq")])
    }
    .environment(HopperyModel.preview(expertMode: true))
    .frame(width: 1040, height: 360)
}
