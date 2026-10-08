//
//  ZerobrewBackend.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 01.10.26.
//

import BrewCore
import Foundation
import Synchronization

/// zerobrew (https://github.com/zerobrewhq/zerobrew): a fast Homebrew-compatible installer for command line tools.
///
/// zerobrew installs formulae (and binary-only casks as `cask:<token>`); it can't install `.app` casks.
/// Versions before 0.3.0 have no `upgrade` command; upgrades then reinstall the package.
public struct ZerobrewBackend: PackageBackend {
    public var kind: SourceKind { .zerobrew }

    /// zerobrew's root and prefix on macOS.
    static let root = "/opt/zerobrew"
    static let note = "Command line tools only"

    static let queryTimeout: Duration = .seconds(180)
    static let versionTimeout: Duration = .seconds(20)

    /// Where zerobrew may be installed, most likely first.
    static var defaultLocations: [String] {
        let home = ShellEnvironment.homeDirectory.path
        return ["\(home)/.local/bin/zb", "\(home)/.zerobrew/bin/zb", "/opt/homebrew/bin/zb", "/usr/local/bin/zb",
                "\(root)/bin/zb"]
    }

    private let customPath: String?
    let executor: any CommandExecuting
    let rootPath: String
    private let versionCache = VersionCache()

    public init() {
        self.init(executablePath: nil, executor: LiveCommandExecutor())
    }

    init(executablePath: String?, executor: any CommandExecuting, root: String = ZerobrewBackend.root) {
        self.customPath = executablePath
        self.executor = executor
        self.rootPath = root
    }

    var executablePath: String? {
        FileManager.default.firstExecutable(preferring: customPath, in: Self.defaultLocations)
    }

    /// zerobrew has been initialized (`zb init`): its database folder exists and the root is writable.
    var isInitialized: Bool {
        let fm = FileManager.default
        return fm.isDirectory(atPath: rootPath + "/db") && fm.isWritableFile(atPath: rootPath)
    }

    static func environment(root: String, extra: [String: String] = [:]) -> [String: String] {
        ShellEnvironment.base(extra: ["ZEROBREW_ROOT": root, "ZEROBREW_PREFIX": root].merging(extra) { _, new in new })
    }

    /// A command typed into the console.
    public func runConsoleCommand(_ arguments: [String],
                                  onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32 {
        try await executor.stream(command(arguments, at: try requirePath()), onLine: onLine).exitCode
    }

    private func requireInitialized() throws {
        guard isInitialized else {
            throw BrewError.commandFailed(command: "zb", exitCode: 1,
                                          message: "Couldn’t continue because zerobrew isn’t set up yet. Set it up on the Homebrew page, then try again.")
        }
    }

    // MARK: - Detection

    public func detect() async -> BackendStatus {
        guard let path = executablePath else {
            return BackendStatus(isInstalled: false, note: Self.note)
        }
        guard let version = await version(at: path) else {
            return BackendStatus(isInstalled: false, executablePath: path,
                                 note: "zerobrew was found at \(path) but doesn’t start.")
        }
        guard isInitialized else {
            if let owner = ZerobrewInstaller.foreignOwner(of: rootPath) {
                return BackendStatus(isInstalled: false, version: version, executablePath: path,
                                     note: "Set up by another account (\(owner)) · \(Self.note)")
            }
            return BackendStatus(isInstalled: false, version: version, executablePath: path,
                                 note: "Not set up yet · \(Self.note)")
        }
        let lastUpdated = FileManager.default.modificationDate(atPath: rootPath + "/cache/api-cache.sqlite")
        return BackendStatus(isInstalled: true, version: version, executablePath: path, lastUpdated: lastUpdated,
                             supportedKinds: [.formula, .cask], note: Self.note)
    }

    /// Runs `zb --version`; caches the answer for `commandPreview` and upgrade gating.
    func version(at path: String) async -> String? {
        guard let result = try? await executor.run(command(["--version"], at: path), timeout: Self.versionTimeout),
              result.succeeded, let version = ZerobrewParsing.parseVersion(result.stdout) else { return nil }
        versionCache.set(version, for: path)
        return version
    }

    /// The cached `zb --version` answer, or a fresh one.
    private func knownVersion(at path: String) async -> String? {
        if let version = versionCache.version(for: path) { return version }
        return await version(at: path)
    }

    public func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        let path = try requirePath()
        guard isInitialized else { return [] }
        let result = try await executor.run(command(["outdated", "--json"], at: path), timeout: Self.queryTimeout)
        guard result.succeeded else { throw Self.queryFailure(result, command: "zb outdated --json") }
        // zb < 0.3.0 upgrades by uninstall + install with no rollback: never run that unattended. An unknown
        // version counts too, because `upgrade()` then falls back to reinstalling on "unrecognized subcommand".
        let version = await knownVersion(at: path)
        let reinstalls = version.map { !ZerobrewParsing.supportsUpgradeCommand($0) } ?? true
        return try ZerobrewParsing.parseOutdated(result.stdout).map { entry in
            let identity = ZerobrewParsing.identity(forKegNamed: entry.name)
            return PendingUpdate(appID: identity.appID, sourceID: .zerobrew, token: identity.token, kind: identity.kind,
                                 installedVersion: entry.installedVersions.last, availableVersion: entry.currentVersion,
                                 requiresApproval: reinstalls)
        }
    }

    // MARK: - Package operations

    public func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        let name = try ZerobrewParsing.kegName(token: PackageToken.validated(token), kind: kind)
        let path = try requirePath()
        try requireInitialized()
        try await run(["install", name], at: path, activity: .install, token: name, reporter: reporter)
        reporter.progress(1)
    }

    public func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        let name = try ZerobrewParsing.kegName(token: PackageToken.validated(token), kind: kind)
        let path = try requirePath()
        try requireInitialized()
        reporter.phase("Removing")
        try await run(["uninstall", name], at: path, activity: .uninstall, token: name, reporter: reporter)
        reporter.progress(1)
    }

    public func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        throw BrewError.unsupported("Couldn’t keep this app up to date with zerobrew. Use Homebrew for apps you installed another way.")
    }

    // MARK: - Maintenance

    public func installManager(reporter: OperationReporter) async throws {
        // A working zb (e.g. Homebrew's copy) only needs `zb init`; a second copy in ~/.local/bin would shadow it.
        var existing: String?
        if let path = executablePath, await version(at: path) != nil { existing = path }
        try await ZerobrewInstaller(executor: executor, root: rootPath)
            .install(existingExecutable: existing, reporter: reporter)
        versionCache.clear()
    }

    /// zerobrew's latest GitHub release when it is newer than this copy and Hoppery can install it (Homebrew's
    /// copy updates with the Homebrew packages instead).
    public func availableManagerUpdate() async -> String? {
        guard let path = executablePath, ZerobrewInstaller.canSelfUpdate(executableAt: path),
              let current = await version(at: path),
              let latest = try? await GitHubRelease.latest(repository: ZerobrewInstaller.repository),
              VersionComparator.isNewer(latest.version, than: current) else { return nil }
        return latest.version
    }

    // MARK: - Preview

    public func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        let quoted = ShellCommand.quote(ZerobrewParsing.kegName(token: token, kind: kind))
        switch action {
        case .install:
            return "zb install \(quoted)"
        case .upgrade:
            if let path = executablePath, let version = versionCache.version(for: path),
               !ZerobrewParsing.supportsUpgradeCommand(version) {
                return "zb uninstall \(quoted) && zb install \(quoted)"
            }
            return "zb upgrade \(quoted)"
        case .uninstall, .uninstallRemovingData:
            return "zb uninstall \(quoted)"
        case .adopt:
            return ""
        }
    }
}

/// Remembers `zb --version` per executable so previews and upgrades don't spawn a process each time.
private final class VersionCache: Sendable {
    private let storage = Mutex<[String: String]>([:])

    func version(for path: String) -> String? { storage.withLock { $0[path] } }
    func set(_ version: String, for path: String) { storage.withLock { $0[path] = version } }
    func clear() { storage.withLock { $0.removeAll() } }
}
