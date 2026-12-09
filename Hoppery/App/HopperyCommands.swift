//
//  HopperyCommands.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import FeatureLibrary
import FeatureSettings
import SwiftUI

/// The app's menu commands. Items that never apply in the current mode are left out rather than disabled.
struct HopperyCommands: Commands {
    let model: HopperyModel
    let navigation: AppNavigation
    let appLists: AppListTransfer

    var body: some Commands {
        let expert = model.preferences.expertMode

        CommandGroup(replacing: .appInfo) {
            Button("About Hoppery") { AboutPanel.show() }
        }
        CommandGroup(after: .appInfo) {
            CheckForUpdatesCommand(model: model)
        }

        // Where a Mac app opens and exports documents.
        CommandGroup(replacing: .importExport) {
            Button("Open App List…") {
                Task { await appLists.chooseList(model: model) }
            }
            .keyboardShortcut("o", modifiers: [.command])
            .disabled(appLists.opened != nil)
            Button("Export App List…") {
                Task { await appLists.exportApps(model: model) }
            }
            .disabled(!model.hasLoadedInstalled)
        }

        // In place of Show/Hide Toolbar and Customize Toolbar: the toolbar holds the search field, which stays.
        CommandGroup(replacing: .toolbar) {
            if expert {
                Button(navigation.showsConsole ? "Hide Console" : "Show Console") {
                    navigation.showsConsole.toggle()
                }
                .keyboardShortcut("y", modifiers: [.command, .shift])
                Divider()
            }
            Toggle("Expert Mode", isOn: Binding(
                get: { model.preferences.expertMode },
                set: { model.setExpertMode($0) }
            ))
            .keyboardShortcut("e", modifiers: [.command, .option])
        }

        // No "Hide Sidebar": the sidebar can't be hidden.
        CommandGroup(replacing: .sidebar) {}

        // Right after Settings… (SwiftUI's Settings item follows the `.appSettings` group, so this goes before
        // Services).
        CommandGroup(before: .systemServices) {
            UninstallHopperyCommand(model: model)
            Divider()
        }

        CommandGroup(before: .singleWindowList) {
            ShowWelcomeCommand(model: model)
            ShowActivityLogCommand()
        }

        // AppKit drops the system Quit item's request while a sheet is attached (see `AppDelegate.quit`).
        CommandGroup(replacing: .appTermination) {
            Button("Quit Hoppery") { AppDelegate.quit() }
                .keyboardShortcut("q", modifiers: [.command])
        }

        // Without a Help Book the system's own item would end in "Help isn't available"; the search field stays.
        CommandGroup(replacing: .help) {
            Link("Hoppery Help", destination: ProductLinks.guide)
            Divider()
            Link("Hoppery Website", destination: ProductLinks.website)
            Link("Contact Support", destination: ProductLinks.support)
            Link("Report a Bug", destination: ProductLinks.bugReport(version: AppVersion.display,
                                                                     system: AppVersion.system))
            Divider()
            Button("Copy Support Information") {
                Clipboard.copy(model.supportInformation())
                model.showBanner(String(localized: "Support information copied"), kind: .done)
            }
        }

        CommandMenu("Store") {
            let destinations = SidebarContents(model: model).destinations
            ForEach(destinations) { item in
                Button(item.title(expert: expert)) { navigation.show(item) }
                    .keyboardShortcut(Self.shortcut(for: item, in: destinations), modifiers: [.command])
            }
            Divider()
            Button("Search") { navigation.focusSearch() }
                .keyboardShortcut("f", modifiers: [.command])
            Button("Back") { navigation.goBack() }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(navigation.path.isEmpty)
            Button("Forward") { navigation.goForward() }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!navigation.canGoForward)
            // ⌘R reloads what's shown: the catalog, and on Updates the update check too.
            Button("Reload Page") {
                Task {
                    await model.refreshCatalog(policy: .reload)
                    if navigation.selection == .updates { await model.checkForUpdates() }
                }
            }
            .keyboardShortcut("r", modifiers: [.command])
            Divider()
            Button("Check for App Updates") {
                Task { await model.checkForUpdates() }
            }
            Button("Update All") {
                navigation.show(.updates)
                Task { await model.updateAll() }
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(model.pendingUpdates.isEmpty)
            // Outside expert mode the package managers always update by themselves.
            if expert {
                Button("Update Package Managers") {
                    model.updateManagers()
                }
            }
        }
    }

    /// ⌘1 for the first destination, ⌘2 for the second, and so on (at most nine).
    private static func shortcut(for item: SidebarItem, in destinations: [SidebarItem]) -> KeyEquivalent {
        let position = (destinations.firstIndex(of: item) ?? 0) + 1
        return KeyEquivalent(Character(String(min(position, 9))))
    }
}

/// Hoppery → Check for Updates…: a view, so the item follows the updater's state (a command reads it only once).
private struct CheckForUpdatesCommand: View {
    let model: HopperyModel

    var body: some View {
        Button("Check for Updates…") { model.selfUpdater?.checkForUpdates() }
            .disabled(model.selfUpdater?.canCheckForUpdates != true)
    }
}

/// Window → Activity Log. The shortcut is this command's, never the scene's (see `HopperyApp`).
private struct ShowActivityLogCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Activity Log") { openWindow(id: AppWindow.activityLog) }
            .keyboardShortcut("l", modifiers: [.command, .option])
    }
}

/// Window → Welcome to Hoppery: the welcome pages again, in the store window (opened if it was closed).
private struct ShowWelcomeCommand: View {
    let model: HopperyModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Welcome to Hoppery") {
            model.requestOnboarding()
            openWindow(id: AppWindow.main)
            NSApplication.shared.activate()
        }
    }
}
