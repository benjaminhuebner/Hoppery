//
//  HomebrewBackend.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.08.26.
//

import BrewCore
import Foundation

/// Homebrew casks and formulae. Every call is argv-based with a fixed environment and runs off the main actor;
/// installs, upgrades and removals run in a pseudo-terminal so Homebrew draws byte progress for `BrewOutputParser`.
public struct HomebrewBackend: PackageBackend {
    public var kind: SourceKind { .homebrew }

    static let appleSiliconLocation = "/opt/homebrew/bin/brew"
    static let intelLocation = "/usr/local/bin/brew"
    /// Standard locations, Apple silicon first.
    static let defaultLocations = [appleSiliconLocation, intelLocation]

    static let queryTimeout: Duration = .seconds(180)
    static let versionTimeout: Duration = .seconds(20)

    private let customPath: String?
    let executor: any CommandExecuting
    /// Installs (if needed) and locates the askpass helper. Tests pass none, so they never write it.
    private let askpass: @Sendable () -> URL?
    /// How long commands wait out another Homebrew process (`HomebrewLock`).
    let lockWait: LockWait
    /// Runs repairs that need administrator rights (`AdminRunner`; tests record them instead).
    let administrator: AdministratorAccess
    /// When `brew doctor` last ran after a failure, and its report until the model takes it.
    let health = HomebrewHealthState()
    /// The home folder and Info.plist reader for installed casks' apps; tests pass their own.
    private let home: @Sendable () -> URL
    private let readApp: @Sendable (URL) -> AppBundleInfo?

    public init() {
        self.init(executablePath: nil, executor: LiveCommandExecutor(),
                  askpass: { AskpassHelper.forSudo() })
    }

    init(executablePath: String?, executor: any CommandExecuting,
         askpass: @escaping @Sendable () -> URL? = { nil }, lockWait: LockWait = .standard,
         administrator: AdministratorAccess = .live,
         home: @escaping @Sendable () -> URL = { ShellEnvironment.homeDirectory },
         readApp: @escaping @Sendable (URL) -> AppBundleInfo? = { AppBundleReader.read(at: $0) }) {
        self.customPath = executablePath
        self.executor = executor
        self.askpass = askpass
        self.lockWait = lockWait
        self.administrator = administrator
        self.home = home
        self.readApp = readApp
    }

    /// The `brew` executable that will be used, if any.
    var executablePath: String? {
        FileManager.default.firstExecutable(preferring: customPath, in: Self.defaultLocations)
    }

    /// Environment for every brew call. Autoremove is off because `brew uninstall`/`cleanup` would also remove
    /// dependencies used from Terminal; Hoppery removes dependencies itself. Install cleanup follows `brew.env`.
    static func environment(askpass: URL? = AskpassHelper.forSudo()) -> [String: String] {
        var extra = [
            "HOMEBREW_NO_ASK": "1",
            "HOMEBREW_NO_AUTO_UPDATE": "1",
            // Still refresh the JSON API data, otherwise `outdated` goes stale between `brew update` runs.
            "HOMEBREW_FORCE_API_AUTO_UPDATE": "1",
            "HOMEBREW_NO_ENV_HINTS": "1",
            "HOMEBREW_NO_AUTOREMOVE": "1",
        ]
        if let askpass {
            extra["SUDO_ASKPASS"] = askpass.path
        }
        return ShellEnvironment.base(extra: extra)
    }

    func command(_ arguments: [String], at path: String, pty: Bool = false) -> ShellCommand {
        ShellCommand(executable: path, arguments: arguments, environment: Self.environment(askpass: askpass()),
                     usePTY: pty)
    }

    /// `--cask` or `--formula`.
    static func flag(for kind: PackageKind) -> String {
        switch kind {
        case .cask: "--cask"
        case .formula: "--formula"
        }
    }

    func requirePath() throws -> String {
        guard let path = executablePath else { throw BrewError.managerNotInstalled(.homebrew) }
        return path
    }

    // MARK: - Console

    /// A command typed into the console. Its `sudo` always asks in Hoppery's password dialog, never using the
    /// password the helper keeps.
    public func runConsoleCommand(_ arguments: [String],
                                  onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32 {
        let path = try requirePath()
        let dialog = askpass() == nil ? nil : try? AskpassHelper.install()
        let command = ShellCommand(executable: path, arguments: arguments, environment: Self.environment(askpass: dialog))
        return try await executor.stream(command, onLine: onLine).exitCode
    }

    // MARK: - Detection

    public func detect() async -> BackendStatus {
        guard let path = executablePath else { return .notInstalled }
        do {
            let result = try await executor.run(command(["--version"], at: path), timeout: Self.versionTimeout)
            guard result.succeeded, let version = Self.parseVersion(result.stdout) else {
                let reason = result.lastErrorLine ?? String(localized: "exit code \(result.exitCode)", bundle: #bundle)
                return BackendStatus(isInstalled: false, executablePath: path,
                                     note: String(localized: "Homebrew was found but doesn’t work: \(reason)",
                                                  bundle: #bundle))
            }
            return BackendStatus(isInstalled: true, version: version, executablePath: path,
                                 lastUpdated: Self.lastUpdated(brewPath: path), supportedKinds: [.cask, .formula],
                                 blocker: await blocker())
        } catch {
            return BackendStatus(isInstalled: false, executablePath: path,
                                 note: String(localized: "Homebrew was found but doesn’t work: \(error.brewMessage)",
                                              bundle: #bundle))
        }
    }

    /// What keeps a working Homebrew from running its commands, checked the way `brew.sh` does: `xcrun --find clang`
    /// fails and names the license until Xcode's agreement is accepted (`brew --version` answers regardless).
    /// `xcrun` isn't asked without selected developer tools: macOS would then show its install dialog.
    private func blocker() async -> BackendBlocker? {
        let selected = try? await executor.run(
            ShellCommand(executable: "/usr/bin/xcode-select", arguments: ["--print-path"]), timeout: Self.versionTimeout)
        guard let selected, selected.succeeded,
              !selected.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let probe = try? await executor.run(
            ShellCommand(executable: "/usr/bin/xcrun", arguments: ["--find", "clang"]), timeout: Self.versionTimeout)
        guard let probe, !probe.succeeded,
              (probe.stdout + probe.stderr).localizedCaseInsensitiveContains("license") else { return nil }
        return .xcodeLicense
    }

    /// Accepts Xcode's license agreement (`xcodebuild -license accept`) with administrator rights. The caller has
    /// shown the user what they agree to.
    public func resolve(_ blocker: BackendBlocker, reporter: OperationReporter) async throws {
        switch blocker {
        case .xcodeLicense:
            try await AdminRunner.run("/usr/bin/xcodebuild -license accept",
                                      prompt: String(localized: "Hoppery wants to accept the Xcode license agreement.",
                                                     bundle: #bundle),
                                      reporter: reporter)
        }
    }

    /// "Homebrew 7.0.13-138-g097e0b5" → "7.0.13".
    static func parseVersion(_ output: String) -> String? {
        guard let line = output.split(whereSeparator: \.isNewline).first(where: { $0.contains("Homebrew") }),
              let range = line.range(of: #"\d+(\.\d+)+"#, options: .regularExpression) else { return nil }
        return String(line[range])
    }

    /// The version `brew --version` reports, or nil when it doesn't answer.
    private func version(at path: String) async -> String? {
        guard let result = try? await executor.run(command(["--version"], at: path), timeout: Self.versionTimeout),
              result.succeeded else { return nil }
        return Self.parseVersion(result.stdout)
    }

    /// Last `brew update` (git fetch) or API data refresh, whichever is newer.
    private static func lastUpdated(brewPath: String) -> Date? {
        let fm = FileManager.default
        let repository = URL(fileURLWithPath: brewPath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
        var dates: [Date] = []
        if let fetched = fm.modificationDate(atPath: repository.appending(path: ".git/FETCH_HEAD").path) {
            dates.append(fetched)
        }
        let apiCache = ShellEnvironment.homeDirectory.appending(path: "Library/Caches/Homebrew/api")
        for dir in [apiCache, apiCache.appending(path: "internal")] {
            let files = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            for file in files where file.hasSuffix(".jws.json") {
                if let date = fm.modificationDate(atPath: dir.appending(path: file).path) { dates.append(date) }
            }
        }
        return dates.max()
    }

    // MARK: - Installed & outdated

    public func installedPackages() async throws -> [InstalledPackage] {
        let path = try requirePath()
        let result = try await runQuery(command(["info", "--json=v2", "--installed"], at: path))
        let home = self.home()
        let filesystem = HomebrewFilesystem(prefix: HomebrewFilesystem.prefix(forBrewAt: path), home: home,
                                            readApp: readApp)

        guard let response = try? HomebrewInfoResponse.decode(result.stdout) else {
            // brew couldn't produce JSON at all (e.g. a broken tap): read the Caskroom and Cellar directly.
            let scanned = filesystem.casks(excluding: []) + filesystem.formulae(excluding: [])
            if scanned.isEmpty, !result.succeeded {
                throw Self.queryFailure(result, command: "brew info --json=v2 --installed")
            }
            return scanned
        }

        var packages = response.casks.map { HomebrewMapping.installedPackage($0, home: home, readApp: readApp) }
        packages += response.formulae.compactMap(HomebrewMapping.installedPackage)
        // Formulae from untrusted taps fail to load and are left out of the JSON; they're still installed.
        packages += filesystem.formulae(excluding: Set(response.formulae.flatMap(\.allNames)))
        packages += filesystem.casks(excluding: Set(response.casks.flatMap(\.allTokens)))
        return packages
    }

    public func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        let path = try requirePath()
        // `--greedy-auto-updates` adds only `auto_updates true` casks. Plain `--greedy` would also re-download
        // every `version :latest` cask to compare checksums.
        let arguments = ["outdated", "--json=v2"] + (includeSelfUpdating ? ["--greedy-auto-updates"] : [])
        var outdatedCommand = command(arguments, at: path)
        if !includeSelfUpdating {
            // Homebrew 7+ lists auto_updates casks without --greedy when their bundle is stale; keep them out.
            outdatedCommand.environment["HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS"] = "1"
        }
        // Both only read, so they run in parallel: read-only commands take no formula or cask lock, and the shared
        // API download lock waits instead of failing. A concurrent Portable Ruby install can still collide;
        // `runQuery` waits out that lock error.
        async let outdatedRun = runQuery(outdatedCommand)
        async let casksRun = runQuery(command(["info", "--json=v2", "--installed", "--cask"], at: path))

        let outdatedResult = try await outdatedRun
        guard let outdated = try? HomebrewOutdatedResponse.decode(outdatedResult.stdout) else {
            throw Self.queryFailure(outdatedResult, command: "brew " + arguments.joined(separator: " "))
        }

        // Real app versions, auto-update flags and whether an upgrade needs administrator rights. Without them,
        // updates are still reported, just unfiltered.
        var casks: [String: InstalledCaskInfo] = [:]
        if let casksResult = try? await casksRun, let info = try? HomebrewInfoResponse.decode(casksResult.stdout) {
            let home = self.home()
            for cask in info.casks {
                let app = HomebrewMapping.appBundle(for: cask.artifacts, home: home, readApp: readApp)
                let needsAdministrator = cask.artifacts.contains(where: \.needsAdministrator)
                casks[cask.token] = InstalledCaskInfo(token: cask.canonicalToken, appVersion: app?.version,
                                                      autoUpdates: cask.autoUpdates, needsAdministrator: needsAdministrator)
            }
        }
        return HomebrewMapping.pendingUpdates(outdated, casks: casks)
    }

    static func queryFailure(_ result: ProcessResult, command: String) -> BrewError {
        let lines = (result.stderr + "\n" + result.stdout).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let errors = lines.compactMap { BrewOutputParser.dropPrefix($0, "Error:") }
        if result.succeeded, errors.isEmpty {
            return .commandFailed(command: command, exitCode: result.exitCode,
                                  message: String(localized: "Homebrew returned data Hoppery couldn’t read.",
                                                  bundle: #bundle))
        }
        return BrewOutputParser.failure(errorLines: errors, otherLines: lines, tool: .homebrew,
                                        exitCode: result.exitCode, command: command, token: nil)
    }

    // MARK: - Package operations

    /// Arguments for an action, or nil when Homebrew can't perform it for this kind.
    private static func arguments(for action: PackageAction, token: String, kind: PackageKind) -> [String]? {
        let flag = Self.flag(for: kind)
        switch action {
        case .install: return ["install", flag, token]
        case .upgrade: return ["upgrade", flag, token]
        case .uninstall: return ["uninstall", flag, token]
        case .uninstallRemovingData: return kind == .cask ? ["uninstall", "--cask", "--zap", token] : ["uninstall", flag, token]
        case .adopt: return kind == .cask ? ["install", "--cask", "--adopt", token] : nil
        }
    }

    /// The arguments an install really runs: `brew reinstall --cask` for a cask still in the Caskroom whose app is
    /// gone (`brew install` would only say it's already installed), the planned arguments otherwise.
    static func installArguments(_ arguments: [String], action: PackageAction, token: String, kind: PackageKind,
                                 brewPath: String) -> [String] {
        guard action == .install, kind == .cask else { return arguments }
        // The Caskroom folder has the cask's short name, also for a tap's cask ("user/tap/name" → "name").
        let folder = HomebrewFilesystem.prefix(forBrewAt: brewPath).appending(path: "Caskroom")
            .appending(path: TapName.shortName(token))
        guard FileManager.default.isDirectory(atPath: folder.path) else { return arguments }
        return ["reinstall", "--cask", token]
    }

    public func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await perform(.install, token: token, kind: kind, reporter: reporter)
    }

    public func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await perform(.upgrade, token: token, kind: kind, reporter: reporter)
    }

    public func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        try await perform(removeData ? .uninstallRemovingData : .uninstall, token: token, kind: kind, reporter: reporter)
    }

    public func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await perform(.adopt, token: token, kind: kind, reporter: reporter)
    }

    /// `--force`: without it Homebrew refuses because the app isn't where it put it.
    public func forgetRemovedApp(token: String) async throws {
        let token = try PackageToken.validated(token)
        let path = try requirePath()
        try await runWaitingForLock(command(["uninstall", "--cask", "--force", token], at: path),
                                    parser: { BrewOutputParser(tool: .homebrew, action: .uninstall) },
                                    token: token, reporter: .discard)
    }

    private func perform(_ action: PackageAction, token: String, kind: PackageKind,
                         reporter: OperationReporter) async throws {
        let token = try PackageToken.validated(token)
        guard let planned = Self.arguments(for: action, token: token, kind: kind) else {
            throw BrewError.unsupported(String(localized: "Homebrew can only adopt Mac apps, not command line tools.",
                                               bundle: #bundle))
        }
        let path = try requirePath()
        let arguments = Self.installArguments(planned, action: action, token: token, kind: kind, brewPath: path)
        let removes = action == .uninstall || action == .uninstallRemovingData
        reporter.phase(removes ? BrewOutputParser.Phase.removing : BrewOutputParser.Phase.preparing)
        if action == .install || action == .adopt {
            try await requireTrust(for: token, kind: kind)
        }
        // Read before the package is gone: its install receipt goes with it.
        let dependencies = removes ? await installedDependencies(of: token, kind: kind, at: path) : []
        try await runWaitingForLock(command(arguments, at: path, pty: true),
                                    parser: { BrewOutputParser(tool: .homebrew, action: action) },
                                    token: token, reporter: reporter, repairsOnFailure: true)
        if !dependencies.isEmpty {
            await removeOrphanedDependencies(dependencies, of: token, at: path, reporter: reporter)
        }
        reporter.progress(1)
    }

    // MARK: - Maintenance

    public func updateManager(reporter: OperationReporter) async throws {
        let path = try requirePath()
        reporter.phase(String(localized: "Updating Homebrew", bundle: #bundle))
        try await runWaitingForLock(command(["update"], at: path),
                                    parser: { BrewOutputParser(tool: .homebrew, activity: .maintenance) },
                                    token: nil, reporter: reporter)
        // `brew update` can move Homebrew to a new Portable Ruby, which the next brew command installs.
        await setUpRuby(at: path, reporter: reporter)
        reporter.progress(1)
    }

    /// Installs Homebrew's Portable Ruby now if it's missing or outdated (`brew setup-ruby`), in a command of its own.
    /// Otherwise the next brew commands, run together, would each try to install it and all but one fail on its lock.
    /// Best effort: if it fails, the next command fails with Homebrew's own message.
    func setUpRuby(at path: String, reporter: OperationReporter) async {
        reporter.phase(String(localized: "Setting up Homebrew", bundle: #bundle))
        _ = try? await runQuery(command(["setup-ruby"], at: path))
    }

    /// Homebrew's latest release when it is newer than this copy: `brew update` moves to it.
    public func availableManagerUpdate() async -> String? {
        guard let path = executablePath, let current = await version(at: path),
              let latest = try? await GitHubRelease.latest(repository: HomebrewInstaller.repository),
              VersionComparator.isNewer(latest.version, than: current) else { return nil }
        return latest.version
    }

    public func installManager(reporter: OperationReporter) async throws {
        if let path = executablePath, let current = await version(at: path) {
            reporter.info(String(localized: "Homebrew \(current) is already installed at \(path).", bundle: #bundle))
            await setUpRuby(at: path, reporter: reporter)
            reporter.progress(1)
            return
        }
        let installer = HomebrewInstaller(executor: executor)
        if ShellEnvironment.isAppleSilicon {
            try await installer.installFromPackage(reporter: reporter)
        } else {
            try await installer.installWithScript(reporter: reporter)
        }
        // The queries that follow would otherwise all start installing Portable Ruby at once.
        if let path = executablePath { await setUpRuby(at: path, reporter: reporter) }
    }

    public func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        guard let arguments = Self.arguments(for: action, token: token, kind: kind) else { return "" }
        return (["brew"] + arguments).map(ShellCommand.quote).joined(separator: " ")
    }

    /// What `install(token:kind:reporter:)` runs right now (`installArguments`).
    public func installCommandPreview(token: String, kind: PackageKind) -> String {
        guard let planned = Self.arguments(for: .install, token: token, kind: kind) else { return "" }
        let arguments = executablePath.map {
            Self.installArguments(planned, action: .install, token: token, kind: kind, brewPath: $0)
        } ?? planned
        return (["brew"] + arguments).map(ShellCommand.quote).joined(separator: " ")
    }
}
