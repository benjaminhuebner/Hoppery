//
//  main.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.10.26.
//

import AppKit
import BrewCatalog
import BrewCore
import BrewUninstall
import BrewEngine
import Foundation

// HopperyAgent: launchd starts it at login and every hour while automatic updates are on
// (`BackgroundItem.updater`). When Hoppery isn't open and the update schedule is due, it runs Hoppery's scheduled
// maintenance (package managers, update check, automatic updates) and exits.
//
//   HopperyAgent           what launchd runs
//   HopperyAgent --check   lists what a pass would update and changes nothing (for trying it out)

let appIsOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: HopperyCode.appIdentifier).isEmpty
let checkOnly = CommandLine.arguments.contains("--check")

// Hoppery keeps itself up to date while it's open.
if appIsOpen && !checkOnly { exit(EXIT_SUCCESS) }
// One scheduled pass at a time: Hoppery takes the same lock for its own, and may have opened since the check above.
// Held for the whole run (the system lets go of it when this process ends). `--check` changes nothing and takes none.
let maintenanceLock = checkOnly ? nil : MaintenanceLock.acquire()
if !checkOnly && maintenanceLock == nil { exit(EXIT_SUCCESS) }
// The app's own settings (this program has a bundle identifier of its own).
guard let defaults = UserDefaults(suiteName: HopperyCode.appIdentifier) else { exit(EXIT_FAILURE) }

let services = BrewServices(
    catalog: LiveCatalogService(),
    artwork: LiveArtworkService(),
    backends: [.homebrew: HomebrewBackend(), .zerobrew: ZerobrewBackend()],
    leftovers: LeftoverScanner(),
    system: LiveSystemIntegration()
)
let model = HopperyModel(services: services, preferences: Preferences(defaults: defaults))
if checkOnly {
    for line in await model.backgroundPassPreview() { print(line) }
} else {
    await model.runBackgroundPass()
}
maintenanceLock?.release()
exit(EXIT_SUCCESS)
