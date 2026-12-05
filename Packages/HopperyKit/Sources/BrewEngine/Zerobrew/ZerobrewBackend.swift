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
    static let note = String(localized: "Command line tools only", bundle: #bundle)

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

    func command(_ arguments: [String], at path: String, pty: Bool = false) -> ShellCommand {
        ShellCommand(executable: path, arguments: arguments, environment: Self.environment(root: rootPath), usePTY: pty)
    }

    private func requirePath() throws -> String {
        guard let path = executablePath else { throw BrewError.managerNotInstalled(.zerobrew) }
        return path
    }

    /// A command typed into the console.
    public func runConsoleCommand(_ arguments: [String],
                                  onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32 {
        try await executor.stream(command(arguments, at: try requirePath()), onLine: onLine).exitCode
    }

    private func requireInitialized() throws {
        guard isInitialized else {
            throw BrewError.commandFailed(command: "zb", exitCode: 1,
                                          message: String(localized: "Couldn’t continue because zerobrew isn’t set up yet. Set it up on the Homebrew page, then try again.", bundle: #bundle))
        }
    }

    // MARK: - Detection

    public func detect() async -> BackendStatus {
        guard let path = executablePath else {
            return BackendStatus(isInstalled: false, note: Self.note)
        }
        guard let version = await version(at: path) else {
            return BackendStatus(isInstalled: false, executablePath: path,
                                 note: String(localized: "zerobrew was found at \(path) but doesn’t start.",
                                              bundle: #bundle))
        }
        guard isInitialized else {
            if let owner = ZerobrewInstaller.foreignOwner(of: rootPath) {
                return BackendStatus(isInstalled: false, version: version, executablePath: path,
                                     note: String(localized: "Set up by another account (\(owner)) · Command line tools only", bundle: #bundle))
            }
            return BackendStatus(isInstalled: false, version: version, executablePath: path,
                                 note: String(localized: "Not set up yet · Command line tools only", bundle: #bundle))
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

    // MARK: - Installed & outdated

    public func installedPackages() async throws -> [InstalledPackage] {
        let path = try requirePath()
        guard isInitialized else { return [] }
        let result = try await executor.run(command(["list"], at: path), timeout: Self.queryTimeout)
        guard result.succeeded else { throw Self.queryFailure(result, command: "zb list") }
        let dates = ZerobrewDatabase.installedDates(databasePath: rootPath + "/db/zb.sqlite3")
        return ZerobrewParsing.parseList(result.stdout).map { entry in
            let identity = ZerobrewParsing.identity(forKegNamed: entry.name)
            return InstalledPackage(appID: identity.appID, sourceID: .zerobrew, token: identity.token,
                                    kind: identity.kind, installedVersion: entry.version,
                                    installedAt: dates[entry.name])
        }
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

    static func queryFailure(_ result: ProcessResult, command: String) -> BrewError {
        let lines = (result.stderr + "\n" + result.stdout).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let errors = lines.compactMap { BrewOutputParser.dropPrefix($0, "error:") }
        return BrewOutputParser.failure(errorLines: errors, otherLines: lines, tool: .zerobrew,
                                        exitCode: result.exitCode, command: command, token: nil)
    }

    // MARK: - Package operations

    public func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        let name = try ZerobrewParsing.kegName(token: PackageToken.validated(token), kind: kind)
        let path = try requirePath()
        try requireInitialized()
        try await run(["install", name], at: path, activity: .install, token: name, reporter: reporter)
        reporter.progress(1)
    }

    public func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        let name = try ZerobrewParsing.kegName(token: PackageToken.validated(token), kind: kind)
        let path = try requirePath()
        try requireInitialized()

        if let version = await knownVersion(at: path), !ZerobrewParsing.supportsUpgradeCommand(version) {
            reporter.info(String(localized: "zerobrew \(version) has no upgrade command, so \(name) is reinstalled instead. Update zerobrew to upgrade in place.", bundle: #bundle))
            try await reinstall(name, at: path, reporter: reporter)
            return
        }

        let outcome = try await run(["upgrade", name], at: path, activity: .upgrade, token: name, reporter: reporter,
                                    throwOnFailure: false)
        if !outcome.result.succeeded {
            let unknownCommand = outcome.parser.recentLines.contains { $0.contains("unrecognized subcommand") }
            guard unknownCommand else {
                throw outcome.parser.failure(exitCode: outcome.result.exitCode, command: "zb upgrade \(name)", token: name)
            }
            reporter.info(String(localized: "This zerobrew version has no upgrade command, so \(name) is reinstalled instead.", bundle: #bundle))
            try await reinstall(name, at: path, reporter: reporter)
            return
        }
        reporter.progress(1)
    }

    /// Upgrade for zerobrew < 0.3.0: uninstall, then install the current version.
    ///
    /// A cancel is honored only before the uninstall. Past that point it would leave the package removed, so the
    /// reinstall finishes: an unstructured task doesn't inherit the operation's cancellation.
    private func reinstall(_ name: String, at path: String, reporter: OperationReporter) async throws {
        try Task.checkCancellation()
        try await Task {
            try await run(["uninstall", name], at: path, activity: .uninstall, token: name, reporter: reporter)
            do {
                reporter.phase(BrewOutputParser.Phase.preparing)
                try await run(["install", name], at: path, activity: .install, token: name, reporter: reporter)
            } catch {
                let shown = TapName.shortName(name)
                // Stays in the log even if the operation ends up reported as cancelled.
                reporter.info(String(localized: "\(shown) was removed, but the new version couldn’t be installed. \(error.brewMessage)", bundle: #bundle))
                throw BrewError.commandFailed(command: "zb install \(name)", exitCode: 1,
                                              message: String(localized: "Couldn’t install the new version of \(shown), so it’s no longer installed. Get it again in Hoppery.", bundle: #bundle))
            }
        }.value
        reporter.progress(1)
    }

    public func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        let name = try ZerobrewParsing.kegName(token: PackageToken.validated(token), kind: kind)
        let path = try requirePath()
        try requireInitialized()
        reporter.phase(BrewOutputParser.Phase.removing)
        try await run(["uninstall", name], at: path, activity: .uninstall, token: name, reporter: reporter)
        reporter.progress(1)
    }

    public func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        throw BrewError.unsupported(String(localized: "Couldn’t keep this app up to date with zerobrew. Use Homebrew for apps you installed another way.", bundle: #bundle))
    }

    @discardableResult
    private func run(_ arguments: [String], at path: String, activity: BrewOutputParser.Activity, token: String,
                     reporter: OperationReporter, throwOnFailure: Bool = true) async throws -> StreamedCommand.Outcome {
        try await StreamedCommand.run(command(arguments, at: path, pty: true), executor: executor,
                                      parser: BrewOutputParser(tool: .zerobrew, activity: activity),
                                      token: token, reporter: reporter, throwOnFailure: throwOnFailure)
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

    public func updateManager(reporter: OperationReporter) async throws {
        let path = try requirePath()
        try requireInitialized()
        let installer = ZerobrewInstaller(executor: executor, root: rootPath)
        let current = await version(at: path)
        try await installer.selfUpdate(executableAt: path, currentVersion: current, reporter: reporter)
        versionCache.clear()

        reporter.phase(String(localized: "Updating the list of tools", bundle: #bundle))
        reporter.progress(0.9)
        try await StreamedCommand.run(command(["update"], at: path), executor: executor,
                                      parser: BrewOutputParser(tool: .zerobrew, activity: .maintenance),
                                      token: nil, reporter: reporter)
        reporter.progress(1)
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
