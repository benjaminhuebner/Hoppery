//
//  LiveServices.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.07.26.
//

import BrewCatalog
import BrewCore
import BrewUninstall
import BrewEngine

extension BrewServices {
    /// The real implementations: network catalog, zerobrew + Homebrew, leftovers, background items.
    static func live() -> BrewServices {
        // Hoppery's own administrator steps ask with the same dialog as Homebrew's sudo (not osascript's).
        AdminRunner.setAskpass { AskpassHelper.forSudo() }
        let services = BrewServices(
            catalog: LiveCatalogService(),
            artwork: LiveArtworkService(),
            backends: [
                .homebrew: HomebrewBackend(),
                .zerobrew: ZerobrewBackend(),
            ],
            leftovers: LeftoverScanner(),
            system: systemIntegration,
            appListCloud: appListCloud
        )
        #if DEBUG
        if LaunchOptions.safeMode {
            var wrapped = LaunchOptions.sampleLibrary ? SampleLibrary.wrap(services) : services
            if LaunchOptions.sampleUpdateDates { wrapped.catalog = SampleUpdateDates(base: wrapped.catalog) }
            return SafeMode.wrap(wrapped)
        }
        #endif
        return services
    }

    /// iCloud's key-value store. Debug builds aren't signed for iCloud; `-debugCloudLists YES` gives them two other
    /// Macs' lists in memory instead.
    private static var appListCloud: any AppListCloud {
        #if DEBUG
        if LaunchOptions.debugCloudLists { return InMemoryAppListCloud(SampleCloudLists.lists) }
        #endif
        return UbiquitousAppListCloud()
    }

    /// Debug builds never register the updater or the helper with macOS, which would start real updates and a root
    /// daemon.
    private static var systemIntegration: any SystemIntegrating {
        #if DEBUG
        NoSystemIntegration()
        #else
        LiveSystemIntegration()
        #endif
    }
}
