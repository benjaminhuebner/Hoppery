//
//  UpdatesSettingsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Settings → Updates: automatic app updates, how often Hoppery checks, self-updating apps, and the apps left out of
/// automatic updates. The package managers' own update switches are on the Homebrew page.
struct UpdatesSettingsView: View {
    @EnvironmentModel private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section("Automatic Updates") {
                Toggle(isOn: Binding(
                    get: { model.preferences.autoUpdateApps },
                    set: { on in withBrewAnimation(Theme.Motion.smooth) { model.preferences.autoUpdateApps = on } }
                )) {
                    Text("Update apps automatically")
                    Text("Also while Hoppery is closed.")
                }
                .goldSwitch()
                if model.backgroundItems[.updater] == .requiresApproval,
                   model.preferences.autoUpdateApps || model.preferences.updatesManagersAutomatically {
                    LabeledContent {
                        Button("Open System Settings") { model.openLoginItemsSettings() }
                    } label: {
                        Text("Updates wait while Hoppery is closed")
                        Text("Turn on Hoppery in Login Items & Extensions.")
                    }
                }
                Picker(selection: $preferences.updateFrequency) {
                    ForEach(UpdateFrequency.allCases) { frequency in
                        Text(frequency.title).tag(frequency)
                    }
                } label: {
                    Text("Check for updates")
                    Text(lastChecked)
                }
                Toggle(isOn: $preferences.includeSelfUpdatingApps) {
                    Text("Include apps that update themselves")
                    Text("Such as browsers, which have their own updater.")
                }
                .goldSwitch()
                .help(ifAny: model.preferences.expertMode ? "brew outdated --greedy" : nil)
            }
            .onChange(of: model.preferences.updateFrequency) {
                model.startBackgroundLoop()
            }
            // The background updater is registered while either kind of automatic update is on.
            .onChange(of: model.preferences.autoUpdateApps || model.preferences.updatesManagersAutomatically) {
                Task { await model.syncBackgroundItems() }
            }
            .onChange(of: model.preferences.includeSelfUpdatingApps) {
                // The list of updates depends on this setting (Homebrew `--greedy`), so refresh it.
                Task { await model.checkForUpdates(userInitiated: false) }
            }

            // Only while apps update automatically; the exclusions are kept while the section is hidden.
            if model.preferences.autoUpdateApps {
                ExcludedAppsSection()
            }
        }
        .formStyle(.grouped)
    }

    private var lastChecked: String {
        model.isCheckingForUpdates ? "Checking…" : Formatters.lastChecked(model.preferences.lastUpdateCheck)
    }
}

/// The apps left out of automatic updates, each with a remove button; the last row adds one.
private struct ExcludedAppsSection: View {
    @EnvironmentModel private var model

    private struct Item: Identifiable {
        let id: AppID
        let name: String
        let detail: String
        let app: CatalogApp?
    }

    private static let iconSize: CGFloat = 24

    var body: some View {
        let items = excludedItems
        Section {
            if items.isEmpty {
                Text("Every app is updated automatically.")
                    .foregroundStyle(.brewTextSecondary)
            } else {
                ForEach(items) { item in
                    row(item)
                }
            }
            addMenu
        } header: {
            Text("Not Updated Automatically")
        } footer: {
            if !items.isEmpty {
                Text("You update these yourself in Updates.")
                    .captionText()
            }
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Group {
                if let app = item.app {
                    AppIconView(app: app, size: Self.iconSize)
                } else {
                    AppIconView(request: ArtworkRequest(appID: item.id, name: item.name),
                                isCommandLine: item.id.kind == .formula, size: Self.iconSize)
                }
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(item.name)
                    .lineLimit(1)
                Text(item.detail)
                    .captionText()
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Theme.Spacing.s)
            Button {
                withBrewAnimation(Theme.Motion.snappy) {
                    model.preferences.setAutoUpdate(true, for: item.id)
                }
            } label: {
                Label("Remove", systemImage: "minus.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.brewTextSecondary)
            .help("Update \(item.name) automatically again")
            .accessibilityLabel("Update \(item.name) automatically again")
        }
    }

    private var addMenu: some View {
        let candidates = model.installedApps.filter { !model.preferences.autoUpdateExclusions.contains($0.id) }
        return HStack {
            Menu {
                ForEach(candidates) { app in
                    Button(app.name) {
                        withBrewAnimation(Theme.Motion.snappy) {
                            model.preferences.setAutoUpdate(false, for: app.id)
                        }
                    }
                }
            } label: {
                Label("Add App", systemImage: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(candidates.isEmpty)
            .help("Choose an app that Hoppery shouldn’t update automatically")
            Spacer(minLength: 0)
        }
    }

    private var excludedItems: [Item] {
        let isExpert = model.preferences.expertMode
        return model.preferences.autoUpdateExclusions.map { id in
            let app = model.app(id)
            let name = app?.name ?? id.token
            let detail: String
            if let installed = model.installedPackage(for: id) {
                let version = installed.installedVersion.map(Formatters.version) ?? "Installed"
                if isExpert, let source = model.source(installed.sourceID)?.name {
                    detail = "\(source) · \(version)"
                } else {
                    detail = version
                }
            } else {
                detail = "Not installed"
            }
            return Item(id: id, name: name, detail: detail, app: app)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

#Preview("Updates") {
    let model = HopperyModel.preview()
    model.preferences.autoUpdateApps = true
    model.preferences.autoUpdateExclusions = [.cask("iterm2"), .formula("jq")]
    return UpdatesSettingsView()
        .settingsPane()
        .environment(model)
}

#Preview("Updates, nothing excluded, dark") {
    UpdatesSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview(expertMode: true))
        .preferredColorScheme(.dark)
}
