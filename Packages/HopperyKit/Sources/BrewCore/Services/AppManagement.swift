//
//  AppManagement.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import AppKit
import CoreServices
import Foundation
import Security

/// Whether Hoppery may update and remove other apps: macOS's App Management permission. Without it macOS refuses
/// Homebrew's changes to app bundles with "Operation not permitted".
public enum AppManagementStatus: Sendable, Hashable {
    /// Not checked yet.
    case unknown
    case allowed
    case notAllowed
    /// No app on this Mac can tell (none from another developer that this account may change, as on a new Mac).
    case cannotTell

    /// The failure message shown when macOS refused to change an app (`BrewOutputParser`).
    public static let refusalMessage = String(
        localized: "Couldn’t make the change because macOS blocked it. Allow Hoppery in System Settings → Privacy & Security → App Management, then try again.",
        bundle: #bundle)

    /// Whether an operation's failure message is macOS refusing to change an app.
    public static func isRefusal(_ message: String) -> Bool {
        message.contains("App Management") || message.contains(paneName)
    }

    /// The settings pane's name as the failure messages write it.
    private static let paneName = String(localized: "App Management", bundle: #bundle,
                                         comment: "The pane in System Settings → Privacy & Security.")
}

/// Checks the App Management permission, which has no API, by opening a file inside another developer's app for
/// writing and closing it. Without the permission macOS answers "Operation not permitted". Only launched apps are
/// protected, so the most recently used are tried first.
public enum AppManagementProbe {
    /// The settings pane with the App Management list.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!

    /// - Parameter apps: app bundles to try first (the ones Homebrew installed), then the other apps in the
    ///   Applications folders. Apple's apps, Hoppery's own, unsigned ones and ones this account can't change by
    ///   file permissions don't tell and are skipped.
    public static func status(trying apps: [URL]) -> AppManagementStatus {
        var seen = Set<String>()
        let candidates = (apps + applicationsFolderApps()).filter { seen.insert($0.standardizedFileURL.path).inserted }
        // Recently opened apps are sure to be protected; the rest keep their order.
        let ordered = candidates.enumerated()
            .map { (index: $0.offset, app: $0.element, used: lastUsed($0.element)) }
            .sorted { lhs, rhs in
                switch (lhs.used, rhs.used) {
                case let (left?, right?): return left > right
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): return lhs.index < rhs.index
                }
            }
            .map(\.app)
        for app in ordered {
            switch probe(app) {
            case .allowed?: return .allowed
            case .notAllowed?: return .notAllowed
            default: continue
            }
        }
        return .cannotTell
    }

    /// Opens System Settings at App Management.
    @MainActor
    public static func openSettings() {
        NSWorkspace.shared.open(settingsURL)
    }

    /// The answer one app gives, or nil when it doesn't tell.
    static func probe(_ app: URL) -> AppManagementStatus? {
        let info = app.appending(path: "Contents/Info.plist")
        let path = info.path
        guard let bundleID = Bundle(url: app)?.bundleIdentifier,
              !bundleID.hasPrefix("com.apple."), !bundleID.hasPrefix("com.benjaminhuebner."),
              // Downloaded and never opened: not protected yet, so it would say "allowed" either way.
              !isQuarantinedAndNeverOpened(app),
              // The account may change the file by its permissions, so a refusal can only be App Management's.
              FileManager.default.isWritableFile(atPath: path),
              teamIdentifier(of: app) != nil else { return nil }
        let descriptor = open(path, O_WRONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .allowed
        }
        return errno == EPERM ? .notAllowed : nil
    }

    /// The quarantine mark of a download that nobody opened yet: its flags lack 0x40, "approved by the user", which
    /// Gatekeeper sets at the first launch.
    static func isQuarantinedAndNeverOpened(_ app: URL) -> Bool {
        guard let value = extendedAttribute("com.apple.quarantine", of: app) else { return false }
        return isUnapprovedQuarantine(value)
    }

    /// "0381;6a1b2c3d;Homebrew Cask;" → true (0x40 not set), "03c1;…" → false.
    static func isUnapprovedQuarantine(_ value: String) -> Bool {
        guard let field = value.split(separator: ";").first, let flags = UInt32(field, radix: 16) else { return false }
        return flags & 0x40 == 0
    }

    private static func extendedAttribute(_ name: String, of url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path -> String? in
            guard let path else { return nil }
            let length = getxattr(path, name, nil, 0, 0, 0)
            guard length > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: length)
            guard getxattr(path, name, &buffer, length, 0, 0) == length else { return nil }
            return String(decoding: buffer, as: UTF8.self)
        }
    }

    /// When the app was last opened, as Spotlight knows it (nil when Spotlight doesn't).
    private static func lastUsed(_ app: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, app as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// Nil for Apple's, ad-hoc signed and unsigned apps, which App Management doesn't protect the same way.
    private static func teamIdentifier(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        return HopperyCode.team(of: code)
    }

    /// The apps directly in /Applications and ~/Applications, at most 40.
    private static func applicationsFolderApps() -> [URL] {
        let home: URL = ShellEnvironment.homeDirectory
        let folders: [URL] = [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]
        var apps: [URL] = []
        for folder in folders {
            let entries: [URL] = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let bundles = entries.filter { $0.pathExtension == "app" }
            apps.append(contentsOf: bundles.sorted { $0.lastPathComponent < $1.lastPathComponent })
        }
        return Array(apps.prefix(40))
    }
}

// MARK: - Other apps' data

/// Whether Hoppery may read and move other apps' containers, which a clean removal trashes with the app. macOS 26 asks
/// once for all apps; after "Don't Allow" only Full Disk Access grants it. macOS 27 never asks: only Full Disk Access
/// grants it (`AppDataAccessProbe.needsFullDiskAccess`).
public enum AppDataAccessStatus: Sendable, Hashable {
    case unknown
    case allowed
    case notAllowed
    /// Nothing on this Mac to look at (macOS 26: no other app keeps data in a container yet, as on a new Mac).
    case cannotTell
}

/// Looks at other apps' data, changing nothing. On macOS 26 it opens another app's container folder; the first time,
/// macOS asks and the call waits for the answer. On macOS 27 it looks for Full Disk Access, which never asks.
public enum AppDataAccessProbe {
    /// System Settings → Privacy & Security → Full Disk Access.
    public static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// macOS 27 never asks about other apps' data: it refuses, and lets the person allow it per app in Files &
    /// Folders, which no longer counts once the app is deleted. Full Disk Access is the one way that lasts.
    public static var needsFullDiskAccess: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    }

    /// Places only Full Disk Access opens. A refused look also puts Hoppery into Full Disk Access's list, switched
    /// off, so the person only turns it on there.
    static let fullDiskAccessPaths = ["~/Library/Safari", "/Library/Application Support/com.apple.TCC/TCC.db"]

    public static func status() -> AppDataAccessStatus {
        if needsFullDiskAccess { return fullDiskAccessStatus() }
        let containers = ShellEnvironment.homeDirectory.appending(path: "Library/Containers")
        let status = status(of: dataFolders(in: containers) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil })
        // After "Don't Allow" Full Disk Access is the way on: looking for it lists Hoppery there.
        if status == .notAllowed { _ = fullDiskAccessStatus() }
        return status
    }

    static func status(of dataFolders: [URL]) -> AppDataAccessStatus {
        for data in dataFolders {
            if let directory = opendir(data.path) {
                closedir(directory)
                return .allowed
            }
            if errno == EPERM || errno == EACCES { return .notAllowed }
        }
        return .cannotTell
    }

    /// Whether Full Disk Access is on, by the first of `paths` that exists.
    static func fullDiskAccessStatus(paths: [String] = fullDiskAccessPaths) -> AppDataAccessStatus {
        let home = ShellEnvironment.homeDirectory.path
        for path in paths.map({ $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 }) {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue, let directory = opendir(path) {
                closedir(directory)
                return .allowed
            }
            if !isFolder.boolValue {
                let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
                if descriptor >= 0 {
                    close(descriptor)
                    return .allowed
                }
            }
            if errno == EPERM || errno == EACCES { return .notAllowed }
        }
        return .cannotTell
    }

    /// The `Data` folders of other developers' apps that are on this Mac. macOS refuses a container whose app is
    /// gone without asking, which would read as a "Don't Allow".
    /// - Parameter isInstalled: whether an app with that bundle identifier is on this Mac.
    static func dataFolders(in containers: URL, isInstalled: (String) -> Bool) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: containers.path)) ?? []
        return entries.sorted().compactMap { name -> URL? in
            let container = containers.appending(path: name)
            // Newer containers are named by a UUID; the container manager's file names the app.
            let owner = UUID(uuidString: name) == nil ? name : containerOwner(container)
            guard let owner, !owner.hasPrefix("com.apple."), !owner.hasPrefix("com.benjaminhuebner."),
                  !name.hasPrefix("."), isInstalled(owner) else { return nil }
            return container.appending(path: "Data")
        }
    }

    /// The bundle identifier in the container manager's file (`MCMMetadataIdentifier`).
    static func containerOwner(_ container: URL) -> String? {
        let metadata = container.appending(path: ".com.apple.containermanagerd.metadata.plist")
        guard let data = try? Data(contentsOf: metadata),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist["MCMMetadataIdentifier"] as? String
    }

    /// Opens System Settings at Full Disk Access.
    @MainActor
    public static func openSettings() {
        NSWorkspace.shared.open(fullDiskAccessURL)
    }
}
