//
//  AdvancedSettingsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.09.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// Settings → Advanced: storage (outside expert mode), troubleshooting, and Uninstall Hoppery.
struct AdvancedSettingsView: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentModel private var model
    @State private var isConfirmingReset = false

    var body: some View {
        Form {
            // In expert mode storage is on the Homebrew page.
            if !model.preferences.expertMode {
                StorageSection()
            }

            Section(localized("Troubleshooting")) {
                if model.preferences.expertMode {
                    LabeledContent {
                        Button(localized("Show in Finder")) {
                            let folder = ShellEnvironment.applicationSupportDirectory
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                        }
                    } label: {
                        Text("Application Support folder", bundle: #bundle)
                        CodeText(Self.applicationSupportPath)
                    }
                }

                LabeledContent {
                    Button(localized("Reset…"), role: .destructive) {
                        isConfirmingReset = true
                    }
                } label: {
                    Text("Reset all settings", bundle: #bundle)
                }
            }

            Section {
                LabeledContent {
                    Button(role: .destructive) {
                        // The sheet opens on the main window: it's taller than this pane, and a sheet taller than
                        // its window hangs out below it.
                        model.requestSelfUninstall()
                        openWindow(id: "main")
                        NSApplication.shared.activate()
                    } label: {
                        UninstallHopperyLabel()
                    }
                } label: {
                    Text("Remove Hoppery from this Mac", bundle: #bundle)
                    Text("Your apps stay and keep working.", bundle: #bundle)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(Text("Reset All Settings?", bundle: #bundle), isPresented: $isConfirmingReset) {
            // Confirms what the person chose, so not destructive-styled (red text is unreadable on the glass).
            Button(localized("Reset"), action: resetSettings)
            Button(localized("Cancel"), role: .cancel) {}
        } message: {
            // With the settings in iCloud the other Macs take the reset over.
            if model.canKeepAppListsInICloud && model.isSignedInToICloud && model.preferences.keepsSettingsInICloud {
                Text("Your apps, sources and the apps you update yourself stay as they are. Your other Macs get the same settings through iCloud.",
                     bundle: #bundle)
            } else {
                Text("Your apps, sources and the apps you update yourself stay as they are.", bundle: #bundle)
            }
        }
    }

    /// The path without creating the folder, unlike `ShellEnvironment.applicationSupportDirectory`.
    private static var applicationSupportPath: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let path = base?.appending(path: "Hoppery", directoryHint: .isDirectory).path ?? "~/Library/Application Support/Hoppery"
        return Formatters.abbreviatedPath(path)
    }

    private func resetSettings() {
        let preferences = model.preferences
        let previous = (preferences.expertMode, preferences.includeSelfUpdatingApps)
        // The per-app exclusions are decisions about specific apps, not settings: keep them, as the dialog says.
        let exclusions = preferences.autoUpdateExclusions
        preferences.resetToDefaults()
        preferences.autoUpdateExclusions = exclusions
        model.startBackgroundLoop()
        // Expert mode's formulae leave the store with it.
        if previous.0 != preferences.expertMode {
            model.rebuildSnapshot()
        }
        // The update list depends on this setting (Homebrew `--greedy`), and the Updates pane that refreshes it
        // on change isn't on screen.
        if previous.1 != preferences.includeSelfUpdatingApps {
            Task { await model.checkForUpdates(userInitiated: false) }
        }
    }
}

/// "Uninstall Hoppery…" in red like the other Uninstall buttons.
private struct UninstallHopperyLabel: View {
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Text("Uninstall Hoppery…", bundle: #bundle)
            .foregroundStyle(isEnabled ? Color.brewDanger : Color.brewTextTertiary)
    }
}

#Preview("Advanced") {
    AdvancedSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview())
}

#Preview("Advanced, expert mode, dark") {
    AdvancedSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview(expertMode: true))
        .preferredColorScheme(.dark)
}
