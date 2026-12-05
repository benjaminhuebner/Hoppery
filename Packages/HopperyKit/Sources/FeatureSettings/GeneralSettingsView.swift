//
//  GeneralSettingsView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Settings → General: expert mode, iCloud and the uninstall default. There is no "Open at login": HopperyAgent
/// updates while Hoppery is closed.
struct GeneralSettingsView: View {
    @EnvironmentModel private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section(localized("Store")) {
                Toggle(isOn: Binding(
                    get: { model.preferences.expertMode },
                    set: { model.setExpertMode($0) }
                )) {
                    Text("Expert mode", bundle: #bundle)
                    Text("Adds command line tools, the Homebrew page and the commands Hoppery runs.", bundle: #bundle)
                }
                .goldSwitch()
            }

            // Only in a copy signed for iCloud; Debug builds have none.
            if model.canKeepAppListsInICloud {
                Section(localized("iCloud")) {
                    Toggle(isOn: Binding(
                        get: { model.preferences.keepsAppListInICloud },
                        set: { model.setKeepsAppListInICloud($0) }
                    )) {
                        Text("Keep a list of my apps in iCloud", bundle: #bundle)
                        Text("So you can install them on your other Macs and add your sources there too.", bundle: #bundle)
                    }
                    .goldSwitch()
                    Toggle(isOn: Binding(
                        get: { model.preferences.keepsSettingsInICloud },
                        set: { model.setKeepsSettingsInICloud($0) }
                    )) {
                        Text("Keep my settings in iCloud", bundle: #bundle)
                        Text("Expert mode, the sidebar and update settings are the same on all your Macs.",
                             bundle: #bundle)
                    }
                    .goldSwitch()
                    if model.preferences.keepsAppListInICloud || model.preferences.keepsSettingsInICloud,
                       !model.isSignedInToICloud {
                        InlineNotice(String(localized: "Sign in to iCloud in System Settings first.", bundle: #bundle),
                                     style: .warning)
                    }
                }
            }

            Section {
                Toggle(isOn: $preferences.removeDataByDefault) {
                    Text("Also move app data to the Trash", bundle: #bundle)
                    Text("Preselected when you uninstall an app.", bundle: #bundle)
                }
                .goldSwitch()
            }
        }
        .formStyle(.grouped)
    }
}

#Preview("General") {
    GeneralSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview())
}

#Preview("General, dark") {
    GeneralSettingsView()
        .settingsPane()
        .environment(HopperyModel.preview())
        .preferredColorScheme(.dark)
}

/// Settings → Permissions: what macOS has to allow, in the order the onboarding asks for it.
struct PermissionsSettingsView: View {
    var body: some View {
        Form {
            AdminAccessSection()
            AppManagementSection()
        }
        .formStyle(.grouped)
    }
}
