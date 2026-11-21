//
//  LeftoverScanner.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.09.26.
//

import AppKit
import BrewCore
import Foundation

/// Finds and removes the support files apps leave behind.
///
/// Declared paths (cask `zap`) come first; their wildcards must name the app. Heuristics follow: folder and file
/// names in Application Support, Caches, Preferences, Containers and similar folders match the bundle id or app name
/// exactly (case-insensitive). Launch agents and daemons, helpers, ByHost preferences, group containers and
/// Application Scripts also match child ids (`<id>.<something>`), except those of another installed app with a longer
/// id (`com.example.app.beta` while uninstalling `com.example.app`). Keychains, iCloud Drive (`Mobile Documents`) and
/// `~/Documents` are outside every allowed root and can't be returned; an app's container can still hold files the
/// user created in that app.
public struct LeftoverScanner: LeftoverService {
    let validator: UninstallPathValidator
    let trashMover: TrashMover
    /// Whether a bundle id belongs to an installed app of its own (a beta, canary or CE edition), not to code
    /// embedded in the app being removed.
    let isOtherApp: @Sendable (String) -> Bool

    /// Scans this user's home folder and `/Library`.
    public init() {
        self.init(homeDirectory: ShellEnvironment.homeDirectory,
                  systemLibrary: URL(fileURLWithPath: "/Library", isDirectory: true),
                  isOtherApp: Self.isInstalledTopLevelApp)
    }

    init(homeDirectory: URL, systemLibrary: URL, isOtherApp: @escaping @Sendable (String) -> Bool) {
        // The uninstall allowlist plus the XDG-style home folders of cross-platform apps.
        validator = UninstallPathValidator(homeDirectory: homeDirectory, systemLibrary: systemLibrary,
                                           additionalHomeRoots: UninstallLocations.leftoverHomeFolders)
        trashMover = TrashMover(homeDirectory: homeDirectory)
        self.isOtherApp = isOtherApp
    }

    /// An app Launch Services knows under `bundleIdentifier` that isn't nested inside another bundle, so the app's
    /// own embedded helpers and login items never count as another app.
    static func isInstalledTopLevelApp(_ bundleIdentifier: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return false
        }
        return !(url.deletingLastPathComponent().path.lowercased() + "/").contains(".app/")
    }

    // MARK: Scan

    @concurrent
    public func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem] {
        var found: [UninstallPathValidator.ResolvedPath] = []
        let owner = Self.owner(bundleIdentifier: bundleIdentifier, appName: appName)
        for declared in declaredPaths {
            if let matches = try? validator.resolve(declared, owner: owner) { found += matches }
        }
        for candidate in heuristicCandidates(bundleIdentifier: bundleIdentifier, appName: appName) {
            if let match = try? validator.validateExisting(candidate) { found.append(match) }
        }

        // A container whose contents already went to the Trash is only its shell, which macOS keeps in place
        // (`TrashMover.trashContents(ofContainer:)`): nothing of the app's is left in it to remove.
        let unique = found.removingNested(path: \.url.path).filter { match in
            !(TrashMover.isManagedContainer(match.url) && TrashMover.isEmptiedContainer(match.url) == true)
        }
        return await withTaskGroup(of: (Int, Int64?).self) { group in
            for (index, match) in unique.enumerated() {
                group.addTask { (index, Self.allocatedSize(of: match.url)) }
            }
            var sizes: [Int: Int64] = [:]
            for await (index, size) in group { sizes[index] = size }
            return unique.enumerated().map { index, match in
                LeftoverItem(url: match.url, kind: Self.kind(forRoot: match.root), sizeBytes: sizes[index],
                             requiresAdmin: match.requiresAdmin)
            }
        }
    }

    /// The same for the scan and the Trash step, so what was listed can be removed. Vendor siblings count: a cask's
    /// `zap` pattern may name one (`com.google.Keystone*` for Chrome), and the sheet decides which found items start
    /// checked (`DeclaredLeftovers`).
    private static func owner(bundleIdentifier: String?, appName: String) -> UninstallOwnership {
        UninstallOwnership(bundleIdentifier: bundleIdentifier, appName: appName, listsUnverifiedVendor: true)
    }

    /// Existing entries in the standard leftover folders whose names match the app (see the type's doc).
    func heuristicCandidates(bundleIdentifier: String?, appName: String) -> [URL] {
        let id = bundleIdentifier?.lowercased().nonBlank.flatMap { UninstallOwnership.isWellFormedIdentifier($0) ? $0 : nil }
        var name = appName.trimmed.lowercased()
        if name.hasSuffix(".app") { name.removeLast(4) }
        let usableName: String? = name.count >= 3 && !name.contains("/") ? name : nil
        guard id != nil || usableName != nil else { return [] }

        let userLibrary = validator.homeDirectory.appending(path: "Library", directoryHint: .isDirectory)
        let systemLibrary = validator.systemLibrary
        var results: [URL] = []

        func collect(_ directory: URL, _ matches: (String) -> Bool) {
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
            for entry in entries.sorted() where matches(entry.lowercased()) {
                results.append(directory.appending(path: entry))
            }
        }
        func isID(_ entry: String, suffix: String = "") -> Bool { id.map { entry == $0 + suffix } ?? false }
        func isIDOrName(_ entry: String) -> Bool { isID(entry) || usableName.map { entry == $0 } ?? false }

        var otherApps: [String: Bool] = [:]
        // "com.example.app.beta.updater.plist" belongs to `com.example.app.beta` when that is an installed app.
        func belongsToOtherApp(_ entry: String) -> Bool {
            guard let id else { return false }
            var name = entry
            for suffix in [".plist", ".savedstate", ".binarycookies"] where name.hasSuffix(suffix) {
                name.removeLast(suffix.count)
                break
            }
            let padded = "." + name + "."
            guard let range = padded.range(of: "." + id + ".") else { return false }
            let rest = padded[range.upperBound...].split(separator: ".").map(String.init)
            guard !rest.isEmpty else { return false }
            var candidates = (1...rest.count).map { id + "." + rest[0..<$0].joined(separator: ".") }
            candidates += rest.map { id + "." + $0 }
            for candidate in candidates {
                let other = otherApps[candidate] ?? isOtherApp(candidate)
                otherApps[candidate] = other
                if other { return true }
            }
            return false
        }
        func startsWithID(_ entry: String, suffix: String) -> Bool {
            guard let id else { return false }
            return entry == id + suffix || (entry.hasPrefix(id + ".") && entry.hasSuffix(suffix) && !belongsToOtherApp(entry))
        }
        // "group.com.example.app", "ABCDE12345.com.example.app.shared" …
        func containsID(_ entry: String) -> Bool {
            guard let id else { return false }
            return ("." + entry + ".").contains("." + id + ".") && !belongsToOtherApp(entry)
        }

        collect(userLibrary.appending(path: "Application Support"), isIDOrName)
        collect(userLibrary.appending(path: "Application Scripts"), containsID)
        collect(userLibrary.appending(path: "Caches"), isIDOrName)
        collect(userLibrary.appending(path: "Preferences")) { isID($0, suffix: ".plist") }
        collect(userLibrary.appending(path: "Preferences/ByHost")) { startsWithID($0, suffix: ".plist") }
        collect(userLibrary.appending(path: "Containers")) { isID($0) }
        if let id { results += uuidContainers(in: userLibrary.appending(path: "Containers"), matching: id) }
        collect(userLibrary.appending(path: "Group Containers"), containsID)
        collect(userLibrary.appending(path: "Saved Application State")) { isID($0, suffix: ".savedstate") }
        collect(userLibrary.appending(path: "HTTPStorages")) { isID($0) || isID($0, suffix: ".binarycookies") }
        collect(userLibrary.appending(path: "WebKit")) { isID($0) }
        collect(userLibrary.appending(path: "Logs"), isIDOrName)
        collect(userLibrary.appending(path: "Cookies")) { isID($0, suffix: ".binarycookies") }
        collect(userLibrary.appending(path: "LaunchAgents")) { startsWithID($0, suffix: ".plist") }

        collect(systemLibrary.appending(path: "Application Support"), isIDOrName)
        collect(systemLibrary.appending(path: "Caches")) { isID($0) }
        collect(systemLibrary.appending(path: "Logs"), isIDOrName)
        collect(systemLibrary.appending(path: "Preferences")) { isID($0, suffix: ".plist") }
        collect(systemLibrary.appending(path: "LaunchAgents")) { startsWithID($0, suffix: ".plist") }
        collect(systemLibrary.appending(path: "LaunchDaemons")) { startsWithID($0, suffix: ".plist") }
        collect(systemLibrary.appending(path: "PrivilegedHelperTools")) { entry in
            guard let id else { return false }
            return entry == id || (entry.hasPrefix(id + ".") && !belongsToOtherApp(entry))
        }
        return results
    }

    /// Sandboxed apps sometimes get UUID-named containers; the container manager records the owner in a
    /// hidden metadata plist.
    private func uuidContainers(in containers: URL, matching id: String) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: containers.path) else { return [] }
        return entries.filter { UUID(uuidString: $0) != nil }.compactMap { entry in
            let folder = containers.appending(path: entry, directoryHint: .isDirectory)
            let metadata = folder.appending(path: TrashMover.containerMetadataName)
            guard let data = try? Data(contentsOf: metadata),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let owner = plist["MCMMetadataIdentifier"] as? String,
                  owner.lowercased() == id else { return nil }
            return folder
        }
    }

    static func kind(forRoot root: URL) -> LeftoverItem.Kind {
        switch root.lastPathComponent {
        case "Application Support": .applicationSupport
        case "Caches": .caches
        case "Preferences": .preferences
        case "Containers": .containers
        case "Group Containers": .groupContainers
        case "Saved Application State": .savedState
        case "Logs": .logs
        case "HTTPStorages": .httpStorages
        case "WebKit": .webKit
        case "Cookies": .cookies
        case "LaunchAgents": .launchAgent
        case "LaunchDaemons": .launchDaemon
        case "PrivilegedHelperTools": .privilegedHelper
        case "Application Scripts": .applicationScripts
        default: .other
        }
    }

    /// Allocated (on-disk) size. Never follows symlinks.
    static func allocatedSize(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isSymbolicLink == true || values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        let fileKeys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: fileKeys, options: [],
                                                              errorHandler: { _, _ in true }) else { return nil }
        var total: Int64 = 0
        var visited = 0
        for case let child as URL in enumerator {
            visited += 1
            if visited % 2048 == 0, Task.isCancelled { return nil }
            let v = try? child.resourceValues(forKeys: Set(fileKeys))
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        return total
    }

    // MARK: Trash

    public func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                            reporter: OperationReporter) async throws {
        reporter.phase("Moving to the Trash")
        let owner = Self.owner(bundleIdentifier: bundleIdentifier, appName: appName)
        var user: [URL] = []
        var admin: [URL] = []
        var rejected: [String] = []

        for item in items {
            let url = item.url.standardizedFileURL
            guard FileProbe.exists(url.path) else { continue }
            if let appRoot = applicationsFolder(containing: url) {
                // An app bundle: admin rights only if the user can't write to its folder.
                if FileManager.default.isWritableFile(atPath: appRoot) { user.append(url) } else { admin.append(url) }
                continue
            }
            do {
                let match = try validator.validateExisting(url, owner: owner)
                if match.requiresAdmin || item.requiresAdmin { admin.append(match.url) } else { user.append(match.url) }
            } catch {
                rejected.append(error.brewMessage)
                reporter.info("Skipped: \(error.brewMessage)")
            }
        }

        try await trashMover.trash(userItems: user.removingNested(path: \.path), adminItems: admin,
                                   prompt: "Hoppery wants to move the app’s files to the Trash.", reporter: reporter)
        if !rejected.isEmpty {
            // Why each one was skipped is in the output ("Skipped: …"), not in the failure line.
            throw BrewError.unsupported("Couldn’t move some files to the Trash.")
        }
    }

    /// For an `.app` bundle in `/Applications` or `~/Applications` (or one folder below), the resolved folder
    /// it lives in. Hoppery itself is never returned.
    private func applicationsFolder(containing url: URL) -> String? {
        guard url.pathExtension.lowercased() == "app",
              let parent = FileProbe.realPath(url.deletingLastPathComponent().path) else { return nil }
        if let own = Bundle.main.bundleURL.standardizedFileURL.path.nonBlank, own == url.path { return nil }
        let roots = ["/Applications", validator.homeDirectory.appending(path: "Applications").path].compactMap(FileProbe.realPath)
        for root in roots {
            if parent == root { return parent }
            if parent.hasPrefix(root + "/"), !parent.dropFirst(root.count + 1).contains("/") { return parent }
        }
        return nil
    }
}
