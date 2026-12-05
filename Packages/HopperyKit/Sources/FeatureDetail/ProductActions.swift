//
//  ProductActions.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// MARK: - Actions

/// Get / Open / Update (with the liquid while working), Uninstall… when installed, and "⋯". Share is in the toolbar
/// (`ProductShareButton`).
struct ProductActionRow: View {
    let app: CatalogApp
    let onUninstall: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            GetButton(app: app, size: .large)
            UninstallButton(app: app, onUninstall: onUninstall)
            ProductActionsMenu(app: app)
        }
        .fixedSize()
    }
}

/// Share in the window's toolbar, sharing the same link as the app's right-click menu (its website, else its page on
/// formulae.brew.sh). The window orders the `.primaryAction` item before the activity indicator.
struct ProductShareButton: View {
    let app: CatalogApp

    var body: some View {
        ShareLink(item: AppContextMenu.link(for: app), subject: Text(app.name),
                  message: app.displaySubtitle.map { Text($0) }) {
            Label(localized("Share"), systemImage: "square.and.arrow.up")
        }
        .help(localized("Share"))
    }
}

/// "Uninstall…" as a real button beside the main action. Reads only whether the app is installed and busy, so it
/// doesn't re-render on every progress tick.
private struct UninstallButton: View {
    let app: CatalogApp
    let onUninstall: () -> Void

    @EnvironmentModel private var model

    var body: some View {
        let isInstalled = model.installedPackage(for: app.id) != nil || model.externallyInstalled[app.id] != nil
        if isInstalled {
            let isBusy = model.activeOperation(for: app.id) != nil
            Button(role: .destructive, action: onUninstall) {
                UninstallLabel()
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(isBusy)
            .help(isBusy ? localized("\(app.name) is busy") : localized("Remove \(app.name) from your Mac"))
            .accessibilityLabel(localized("Uninstall \(app.name)…"))
        }
    }
}

/// "Uninstall…" with the trash in red, in the type of the Get / Open pill beside it. Red on the label, not on the
/// button: a red foreground on the button would tint the bezel. Dimmed while the app is busy.
private struct UninstallLabel: View {
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .semibold))
                .accessibilityHidden(true)
            Text("Uninstall…", bundle: #bundle)
        }
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1)
        .frame(minHeight: 17)
        .foregroundStyle(isEnabled ? AnyShapeStyle(Color.brewDanger) : AnyShapeStyle(.tertiary))
    }
}

// MARK: - Actions menu

/// The "⋯" menu: Show in Finder, Copy Install Command (expert mode), Open Website, Automatic Updates, Keep Up to Date
/// with Hoppery (an app installed without Hoppery).
private struct ProductActionsMenu: View {
    let app: CatalogApp

    @EnvironmentModel private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let package = model.installedPackage(for: app.id)
        let isExternal = package == nil && model.externallyInstalled[app.id] != nil
        let canReveal = !app.isCommandLine && (package != nil || isExternal) && model.canOpen(app.id)
        let canAdopt = isExternal && app.kind == .cask && model.activeOperation(for: app.id) == nil
            && model.managerStatus[.homebrew]?.isInstalled == true
        Menu {
            if canReveal {
                Button(localized("Show in Finder"), systemImage: "folder") {
                    model.revealInFinder(app.id)
                }
            }
            // A Terminal command is for expert mode; everyone else never sees Homebrew's commands.
            if model.preferences.expertMode, let command = model.commandPreview(.install, for: app.id) {
                Button(localized("Copy Install Command"), systemImage: "doc.on.doc") {
                    Clipboard.copy(command)
                }
            }
            if let homepage = app.homepage, homepage.isWebURL {
                Button(localized("Open Website"), systemImage: "safari") {
                    openURL(homepage)
                }
            }
            if package != nil {
                Divider()
                AutomaticUpdatesToggle(appID: app.id)
            }
            if canAdopt {
                Divider()
                Button(localized("Keep Up to Date with Hoppery"), systemImage: "shippingbox") {
                    model.adopt(app.id)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 18, height: 18)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(localized("More"))
        .accessibilityLabel(localized("More actions for \(app.name)"))
    }
}

private struct AutomaticUpdatesToggle: View {
    let appID: AppID

    @EnvironmentModel private var model

    var body: some View {
        let preferences = model.preferences
        Toggle(isOn: Binding(
            get: { !preferences.autoUpdateExclusions.contains(appID) },
            set: { preferences.setAutoUpdate($0, for: appID) }
        )) {
            Label(localized("Automatic Updates"), systemImage: "arrow.triangle.2.circlepath")
        }
        .disabled(!preferences.autoUpdateApps)
        if !preferences.autoUpdateApps {
            Text("Automatic updates are off in Settings", bundle: #bundle)
        }
    }
}
