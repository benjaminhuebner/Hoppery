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
            Section(localized("Automatic Updates")) {
                Toggle(isOn: Binding(
                    get: { model.preferences.autoUpdateApps },
                    set: { on in withBrewAnimation(Theme.Motion.smooth) { model.preferences.autoUpdateApps = on } }
                )) {
                    Text("Update apps automatically", bundle: #bundle)
                    Text("Also while Hoppery is closed.", bundle: #bundle)
                }
                .goldSwitch()
                if model.backgroundItems[.updater] == .requiresApproval,
                   model.preferences.autoUpdateApps || model.preferences.updatesManagersAutomatically {
                    LabeledContent {
                        Button(localized("Open System Settings")) { model.openLoginItemsSettings() }
                    } label: {
                        Text("Updates wait while Hoppery is closed", bundle: #bundle)
                        Text("Turn on Hoppery in Login Items & Extensions.", bundle: #bundle)
                    }
                }
                Picker(selection: $preferences.updateFrequency) {
                    ForEach(UpdateFrequency.allCases) { frequency in
                        Text(frequency.title).tag(frequency)
                    }
                } label: {
                    Text("Check for updates", bundle: #bundle)
                    Text(lastChecked)
                }
                Toggle(isOn: $preferences.includeSelfUpdatingApps) {
                    Text("Include apps that update themselves", bundle: #bundle)
                    Text("Such as browsers, which have their own updater.", bundle: #bundle)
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

            if let updater = model.selfUpdater {
                SelfUpdateSection(updater: updater)
            }
        }
        .formStyle(.grouped)
    }

    private var lastChecked: String {
        model.isCheckingForUpdates
            ? String(localized: "Checking…", bundle: #bundle)
            : Formatters.lastChecked(model.preferences.lastUpdateCheck)
    }
}

/// Updates of Hoppery itself.
private struct SelfUpdateSection: View {
    let updater: any SelfUpdater

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { updater.installsUpdatesAutomatically },
                set: { updater.installsUpdatesAutomatically = $0 }
            )) {
                Text("Update Hoppery automatically", bundle: #bundle)
                Text("New versions are installed when you quit Hoppery.", bundle: #bundle)
            }
            .goldSwitch()
            LabeledContent {
                Button(localized("Check Now")) { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            } label: {
                Text("Version \(AppVersion.display)", bundle: #bundle)
                Text(Formatters.lastChecked(updater.lastUpdateCheck))
            }
        } header: {
            Text(verbatim: "Hoppery")
        }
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
                Text("Every app is updated automatically.", bundle: #bundle)
                    .foregroundStyle(.brewTextSecondary)
            } else {
                ForEach(items) { item in
                    row(item)
                }
            }
            addMenu
        } header: {
            Text("Not Updated Automatically", bundle: #bundle)
        } footer: {
            if !items.isEmpty {
                Text("You update these yourself in Updates.", bundle: #bundle)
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
                Label(localized("Remove"), systemImage: "minus.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.brewTextSecondary)
            .help(localized("Update \(item.name) automatically again"))
            .accessibilityLabel(localized("Update \(item.name) automatically again"))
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
                Label(localized("Add App"), systemImage: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(candidates.isEmpty)
            .help(localized("Choose an app that Hoppery shouldn’t update automatically"))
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
                let version = installed.installedVersion.map(Formatters.version)
                    ?? String(localized: "Installed", bundle: #bundle)
                if isExpert, let source = model.source(installed.sourceID)?.name {
                    detail = "\(source) · \(version)"
                } else {
                    detail = version
                }
            } else {
                detail = String(localized: "Not installed", bundle: #bundle)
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
