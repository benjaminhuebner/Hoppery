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
    public static let refusalMessage =
        "Couldn’t make the change because macOS blocked it. Allow Hoppery in System Settings → Privacy & Security → App Management, then try again."

    /// Whether an operation's failure message is macOS refusing to change an app.
    public static func isRefusal(_ message: String) -> Bool {
        message.contains("App Management")
    }
}

/// Checks the App Management permission, for which macOS has no API: it opens a file inside another developer's app
/// for writing and closes it again, writing nothing. While the permission is missing, macOS answers "Operation not
/// permitted" and shows a notification that lists Hoppery under App Management.
///
/// macOS protects an app only after its first launch, so a download that was never opened doesn't tell, and the apps
/// used last are tried first.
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

/// Whether Hoppery may read and move other apps' containers, which a clean removal trashes with the app. macOS asks
/// once; after "Don't Allow" only Full Disk Access grants it.
public enum AppDataAccessStatus: Sendable, Hashable {
    case unknown
    case allowed
    case notAllowed
    /// No other app keeps data in a container yet (as on a new Mac).
    case cannotTell
}

/// Reads another app's container folder, changing nothing. The first time, macOS asks and the call waits for the
/// answer.
public enum AppDataAccessProbe {
    /// System Settings → Privacy & Security → Full Disk Access.
    public static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    public static func status() -> AppDataAccessStatus {
        let containers = ShellEnvironment.homeDirectory.appending(path: "Library/Containers")
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: containers.path)) ?? []
        for name in entries.sorted() where !name.hasPrefix("com.apple.") && !name.hasPrefix("com.benjaminhuebner.")
            && !name.hasPrefix(".") {
            let data = containers.appending(path: name).appending(path: "Data")
            if let directory = opendir(data.path) {
                closedir(directory)
                return .allowed
            }
            if errno == EPERM || errno == EACCES { return .notAllowed }
        }
        return .cannotTell
    }

    @MainActor
    public static func openSettings() {
        NSWorkspace.shared.open(fullDiskAccessURL)
    }
}
