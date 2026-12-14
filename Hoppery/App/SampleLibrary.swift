//
//  SampleLibrary.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

#if DEBUG
import BrewCore
import Foundation
import Synchronization

/// `-debugSampleLibrary YES` (safe mode): a made-up Homebrew library in place of this Mac's apps, updates and app
/// data, so pictures of the store show nobody's own Mac.
nonisolated enum SampleLibrary {
    private struct Entry {
        let cask: String
        let bundleName: String
        let bundleID: String
        let version: String
        var update: String?
    }

    private static let entries: [Entry] = [
        Entry(cask: "firefox", bundleName: "Firefox.app", bundleID: "org.mozilla.firefox",
              version: "160.0.2", update: "161.0.1"),
        Entry(cask: "visual-studio-code", bundleName: "Visual Studio Code.app", bundleID: "com.microsoft.VSCode",
              version: "1.147.1", update: "1.149.0"),
        Entry(cask: "obsidian", bundleName: "Obsidian.app", bundleID: "md.obsidian",
              version: "1.14.7", update: "1.15.1"),
        Entry(cask: "iina", bundleName: "IINA.app", bundleID: "com.colliderli.iina",
              version: "1.5.1", update: "1.5.2"),
        Entry(cask: "rectangle", bundleName: "Rectangle.app", bundleID: "com.knollsoft.Rectangle", version: "2.0.5"),
        Entry(cask: "vlc", bundleName: "VLC.app", bundleID: "org.videolan.vlc", version: "3.0.24"),
        Entry(cask: "the-unarchiver", bundleName: "The Unarchiver.app", bundleID: "com.macpaw.site.theunarchiver",
              version: "4.3.9"),
        Entry(cask: "raycast", bundleName: "Raycast.app", bundleID: "com.raycast.macos", version: "2.15.1.0"),
    ]

    // A folder that doesn't exist: icons then come from the catalog, never from this Mac's bundles.
    private static let folder = URL(fileURLWithPath: "/Applications/Sample Library", isDirectory: true)

    static func wrap(_ services: BrewServices) -> BrewServices {
        SampleAppBundles.bundles = Dictionary(uniqueKeysWithValues: entries.map {
            ($0.bundleName.lowercased(), folder.appending(path: $0.bundleName))
        })
        var sample = services
        sample.backends = [.homebrew: Backend(kind: .homebrew), .zerobrew: Backend(kind: .zerobrew)]
        sample.leftovers = Leftovers()
        return sample
    }

    fileprivate static var installed: [InstalledPackage] {
        entries.map {
            InstalledPackage(appID: .cask($0.cask), sourceID: .homebrew, token: $0.cask, kind: .cask,
                             installedVersion: $0.version, bundleIdentifier: $0.bundleID)
        } + played.withLock { $0 }
    }

    /// Casks a played install finished in this run; they count as installed like the sample apps.
    private static let played = Mutex<[InstalledPackage]>([])

    static func recordInstall(token: String, appName: String?, version: String) {
        played.withLock {
            $0.append(InstalledPackage(appID: .cask(token), sourceID: .homebrew, token: token, kind: .cask,
                                       installedVersion: version))
        }
        if let appName { SampleAppBundles.bundles?[appName.lowercased()] = folder.appending(path: appName) }
    }

    fileprivate static var updates: [PendingUpdate] {
        entries.compactMap { entry in
            entry.update.map {
                PendingUpdate(appID: .cask(entry.cask), sourceID: .homebrew, token: entry.cask, kind: .cask,
                              installedVersion: entry.version, availableVersion: $0, isSelfUpdating: true)
            }
        }
    }

    /// The sample apps through Homebrew; zerobrew has none. Everything else is the preview backend's.
    private struct Backend: PackageBackend {
        let kind: SourceKind
        private var preview: PreviewBackend { PreviewBackend(kind: kind) }

        func detect() async -> BackendStatus { await preview.detect() }
        func installedPackages() async throws -> [InstalledPackage] { kind == .homebrew ? installed : [] }
        func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
            kind == .homebrew ? updates.filter { includeSelfUpdating || !$0.isSelfUpdating } : []
        }
        func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
            try await preview.install(token: token, kind: kind, reporter: reporter)
        }
        func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
            try await preview.upgrade(token: token, kind: kind, reporter: reporter)
        }
        func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
            try await preview.uninstall(token: token, kind: kind, removeData: removeData, reporter: reporter)
        }
        func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
            try await preview.adopt(token: token, kind: kind, reporter: reporter)
        }
        func installManager(reporter: OperationReporter) async throws { try await preview.installManager(reporter: reporter) }
        func updateManager(reporter: OperationReporter) async throws { try await preview.updateManager(reporter: reporter) }
        func availableManagerUpdate() async -> String? { nil }
        func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
            preview.commandPreview(action, token: token, kind: kind)
        }
    }

    /// The folders the scanner usually finds plus the cask's own `zap` folders, with made-up sizes.
    private struct Leftovers: LeftoverService {
        func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem] {
            let library = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library")
            let id = bundleIdentifier ?? appName
            let declared = declaredPaths.filter { !$0.contains("*") && !$0.contains("com.apple.") }
                .map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            // Spelled as the cask declares it, so the checklist preselects it like a real scan's match.
            func item(_ path: String, _ kind: LeftoverItem.Kind, _ size: Int64) -> LeftoverItem {
                let url = library.appending(path: path)
                return LeftoverItem(url: declared.first { $0.path.lowercased() == url.path.lowercased() } ?? url,
                                    kind: kind, sizeBytes: size)
            }
            var items = [
                item("Application Support/\(appName)", .applicationSupport, 486_000_000),
                item("Caches/\(id)", .caches, 212_000_000),
                item("HTTPStorages/\(id)", .httpStorages, 98_304),
                item("Logs/\(appName)", .logs, 1_400_000),
                item("Preferences/\(id).plist", .preferences, 6_144),
                item("Saved Application State/\(id).savedState", .savedState, 41_000),
            ]
            let known = Set(items.map { $0.url.path.lowercased() })
            for url in declared where !known.contains(url.path.lowercased())
                && url.path.hasPrefix(library.path + "/Application Support/") {
                items.append(LeftoverItem(url: url, kind: .applicationSupport, sizeBytes: 3_200_000))
            }
            return items
        }

        func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                         reporter: OperationReporter) async throws {}
    }
}
#endif
