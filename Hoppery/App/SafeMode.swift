//
//  SafeMode.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

#if DEBUG
import BrewCore
import BrewEngine
import Foundation
import Synchronization

/// Development safety net: with `-safeMode YES` Hoppery reads the real system (catalog, installed apps, updates) but
/// cannot change it. Every mutating call fails with a message.
nonisolated enum SafeMode {
    static func wrap(_ services: BrewServices) -> BrewServices {
        var wrapped = services
        wrapped.backends = services.backends.mapValues { ReadOnlyBackend(base: $0) }
        wrapped.leftovers = ReadOnlyLeftovers(base: services.leftovers)
        wrapped.system = SafeModeSystem(base: services.system)
        return wrapped
    }

    static var refusal: BrewError { .unsupported("Safe mode: Hoppery won’t change this Mac.") }
}

nonisolated private struct ReadOnlyBackend: PackageBackend {
    let base: any PackageBackend
    var kind: SourceKind { base.kind }

    /// `-debugXcodeLicense YES`: Homebrew reports Xcode's license as not accepted until "Agree" was pressed in this
    /// run. Agreeing changes nothing.
    private static let simulatedLicenseAccepted = Mutex(false)
    private var simulatesLicense: Bool {
        kind == .homebrew && LaunchOptions.simulatesXcodeLicense
    }

    func detect() async -> BackendStatus {
        var status = await base.detect()
        if simulatesLicense, status.isInstalled, !Self.simulatedLicenseAccepted.withLock({ $0 }) {
            status.blocker = .xcodeLicense
        }
        return status
    }
    func resolve(_ blocker: BackendBlocker, reporter: OperationReporter) async throws {
        guard simulatesLicense else { throw SafeMode.refusal }
        let journal = CommandJournal.begin(commandLine: "sudo /usr/bin/xcodebuild -license accept")
        defer { journal.end(exitCode: nil, failure: "simulated in safe mode") }
        try await Task.sleep(for: .milliseconds(1500))
        Self.simulatedLicenseAccepted.withLock { $0 = true }
    }
    func installedPackages() async throws -> [InstalledPackage] { try await base.installedPackages() }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] {
        try await base.outdatedPackages(includeSelfUpdating: includeSelfUpdating)
    }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await simulate(.install, token: token, kind: kind, reporter: reporter)
    }
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        try await simulate(.upgrade, token: token, kind: kind, reporter: reporter)
    }
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws { throw SafeMode.refusal }
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws { throw SafeMode.refusal }
    func installManager(reporter: OperationReporter) async throws { throw SafeMode.refusal }
    func updateManager(reporter: OperationReporter) async throws { throw SafeMode.refusal }
    /// Read-only (the installed version and the latest release), so safe mode shows package manager updates too.
    func availableManagerUpdate() async -> String? { await base.availableManagerUpdate() }
    func installCommandPreview(token: String, kind: PackageKind) -> String {
        base.installCommandPreview(token: token, kind: kind)
    }

    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        base.commandPreview(action, token: token, kind: kind)
    }

    /// Typed commands that only read run; anything else is refused.
    func runConsoleCommand(_ arguments: [String], onLine: @escaping @Sendable (ProcessLine) -> Void) async throws -> Int32 {
        let readOnly: Set<String> = [
            "info", "abv", "list", "ls", "search", "-S", "outdated", "config", "--version", "-v", "--prefix",
            "--cellar", "--repository", "--caskroom", "--cache", "deps", "uses", "leaves", "desc", "options",
            "tap-info", "commands", "help", "--help", "-h", "missing", "--env", "formulae", "casks", "cat", "-V",
        ]
        guard let subcommand = arguments.first, readOnly.contains(subcommand) else { throw SafeMode.refusal }
        return try await base.runConsoleCommand(arguments, onLine: onLine)
    }

    // Third-party taps: reads go to Homebrew; adding and removing are refused. Trusting is played, so the trust
    // question can be answered and the install carries on; nothing is written to Homebrew's trust list.

    /// Taps "trusted" in this run.
    private static let simulatedTrust = Mutex<Set<String>>([])

    func tapCatalog(previous: TapCatalog) async throws -> TapCatalog { try await base.tapCatalog(previous: previous) }
    func untrustedTap(of token: String, kind: PackageKind) async -> String? {
        guard let tap = await base.untrustedTap(of: token, kind: kind) else { return nil }
        return Self.simulatedTrust.withLock { $0.contains(tap) } ? nil : tap
    }
    func addTap(_ tap: TapReference, reporter: OperationReporter) async throws { throw SafeMode.refusal }
    func removeTap(_ name: String, reporter: OperationReporter) async throws { throw SafeMode.refusal }
    func trustTap(_ name: String, reporter: OperationReporter) async throws {
        let journal = CommandJournal.begin(commandLine: "brew trust \(ShellCommand.quote(name))")
        defer { journal.end(exitCode: nil, failure: "simulated in safe mode") }
        try await Task.sleep(for: .milliseconds(800))
        Self.simulatedTrust.withLock { _ = $0.insert(name.lowercased()) }
    }

    // Housekeeping: reads go to the manager (the cleanup's dry run, unneeded dependencies, `brew doctor` without
    // repairs); cleaning up and removing are refused. Reports are read-only, so the model writes nothing to
    // housekeeping.json, which the real app shares. `-debugHomebrewNotice` makes the health check report that notice
    // until its button ran (played, changes nothing).

    /// The notice's button ran in this run.
    private static let simulatedNoticeResolved = Mutex(false)
    /// The simulated report went to the model once (it takes reports after operations end).
    private static let simulatedNoticeDelivered = Mutex(false)

    private var simulatedNotice: HomebrewNotice? {
        guard kind == .homebrew, !Self.simulatedNoticeResolved.withLock({ $0 }) else { return nil }
        switch LaunchOptions.homebrewNotice {
        case "permissions": return .repairNeedsPermission
        case "tools": return .developerToolsMissing
        case "toolsOutdated": return .developerToolsOutdated
        case "xcode": return .xcodeOutdated
        case "macos": return .macOSUnsupported
        default: return nil
        }
    }

    func cleanUp(automatic: Bool, reporter: OperationReporter) async throws -> CleanupResult? { throw SafeMode.refusal }
    func cleanupEstimate() async -> Int64? { await base.cleanupEstimate() }
    func unneededDependencies() async throws -> [String] { try await base.unneededDependencies() }
    func removeDependencies(_ names: [String], reporter: OperationReporter) async throws -> CleanupResult {
        throw SafeMode.refusal
    }
    func checkHealth(_ request: HealthCheckRequest, reporter: OperationReporter) async -> HealthReport? {
        var readOnly = request
        readOnly.appliesFixes = false
        var report = await base.checkHealth(readOnly, reporter: reporter)
        if let notice = simulatedNotice {
            var simulated = report ?? HealthReport(isReadOnly: true)
            if !simulated.notices.contains(notice) { simulated.notices.insert(notice, at: 0) }
            report = simulated
        }
        report?.isReadOnly = true
        return report
    }
    func takeHealthReport() -> HealthReport? {
        if let notice = simulatedNotice, Self.simulatedNoticeDelivered.withLock({ delivered in
            defer { delivered = true }
            return !delivered
        }) {
            return HealthReport(notices: [notice], isReadOnly: true)
        }
        return base.takeHealthReport()
    }
    func resolveNotice(_ notice: HomebrewNotice, reporter: OperationReporter) async throws -> HealthReport? {
        guard notice == simulatedNotice, notice.hasAction else { throw SafeMode.refusal }
        let commandLine = notice == .developerToolsMissing
            ? "/usr/bin/xcode-select --install" : "sudo /bin/sh -c '/usr/sbin/chown -R … /opt/homebrew/…'"
        let journal = CommandJournal.begin(commandLine: commandLine)
        defer { journal.end(exitCode: nil, failure: "simulated in safe mode") }
        try await Task.sleep(for: .milliseconds(1500))
        Self.simulatedNoticeResolved.withLock { $0 = true }
        return HealthReport(isReadOnly: true)
    }

    /// Plays an install the way Homebrew reports one (the command, the phases, a download that fills to 85 %, the
    /// install steps) without touching anything, then refuses, or ends like a finished install with
    /// `-safeModeOutcome success`. An install from an untrusted tap stops first, as the real one does.
    private func simulate(_ action: PackageAction, token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        let name = kind == .cask ? "Cask \(token)" : "Bottle \(token)"
        reporter.phase(simulatedPhase("Preparing"))
        if action == .install, let tap = await untrustedTap(of: token, kind: kind) {
            throw BrewError.commandFailed(command: "brew info --json=v2 \(token)", exitCode: 1,
                                          message: TapTrust.refusal(tap: tap))
        }
        // The command the real install would run (a reinstall for a cask Homebrew still lists).
        let commandLine = action == .install
            ? base.installCommandPreview(token: token, kind: kind)
            : base.commandPreview(action, token: token, kind: kind)
        reporter.command(commandLine)
        let journal = CommandJournal.begin(commandLine: commandLine)
        let looksReal = LaunchOptions.sampleLibrary && LaunchOptions.safeModeOutcome == "success"
        defer { looksReal ? journal.end(exitCode: 0) : journal.end(exitCode: nil, failure: "simulated in safe mode") }
        let version = LaunchOptions.simulatedVersion ?? "1.0"
        try await Task.sleep(for: .seconds(LaunchOptions.preparingSeconds))
        reporter.output("==> Fetching downloads for: \(token)")
        reporter.phase(simulatedPhase("Downloading"))
        let megabytes = LaunchOptions.downloadMegabytes ?? 48.0
        for step in 1...60 {
            try await Task.sleep(for: .milliseconds(90))
            let fraction = Double(step) / 60
            reporter.progress(fraction * 0.85)
            if step % 12 == 0 {
                reporter.output(String(format: "⠙ %@ (%@)  Downloading %5.1fMB/%5.1fMB", name, version, fraction * megabytes, megabytes))
            }
        }
        reporter.output(String(format: "✔︎ %@ (%@)  Verified %5.1fMB/%5.1fMB", name, version, megabytes, megabytes))
        reporter.phase(simulatedPhase("Installing"))
        reporter.progress(0.88)
        reporter.output("==> Installing \(name)")
        try await Task.sleep(for: .milliseconds(900))
        reporter.phase(simulatedPhase(kind == .cask ? "Moving to Applications" : "Setting up"))
        reporter.progress(0.93)
        if kind == .cask {
            let app = LaunchOptions.simulatedAppName
            reporter.output(app.map { "==> Moving App '\($0)' to '/Applications/\($0)'" } ?? "==> Moving App to '/Applications'")
        } else {
            reporter.output("==> Linking \(token)")
        }
        try await Task.sleep(for: .milliseconds(700))
        guard LaunchOptions.safeModeOutcome == "success" else { throw SafeMode.refusal }
        if looksReal, kind == .cask {
            SampleLibrary.recordInstall(token: token, appName: LaunchOptions.simulatedAppName, version: version)
            reporter.output("🍺  \(token) was successfully installed!")
            // The reporter's lines reach the console after a moment; the command's end line follows them.
            try await Task.sleep(for: .milliseconds(250))
        } else {
            reporter.output("Safe mode: nothing was installed.", stream: .info)
        }
    }

    /// Plays updates started together the way Homebrew runs them (one command for all, the downloads side by side,
    /// then one install after another; a cancel drops an app that hasn't begun installing) without touching
    /// anything, then refuses each, or ends like finished updates with `-safeModeOutcome success`. Never forwards.
    func upgrade(_ items: [UpgradeItem], control: UpgradeControl) async -> [String: UpgradeOutcome] {
        let success = LaunchOptions.safeModeOutcome == "success"
        var outcomes: [String: UpgradeOutcome] = [:]
        guard kind == .homebrew, let first = items.first else {
            // zerobrew upgrades one at a time.
            for item in items {
                if control.isCancelled(item.token) { outcomes[item.token] = .cancelled; continue }
                do {
                    try await simulate(.upgrade, token: item.token, kind: item.kind, reporter: item.reporter)
                    outcomes[item.token] = .succeeded
                } catch {
                    outcomes[item.token] = .failed(error)
                }
            }
            return outcomes
        }
        let commandLine = (["brew"] + HomebrewBackend.upgradeArguments(items.map(\.token), kind: first.kind))
            .map(ShellCommand.quote).joined(separator: " ")
        let journal = CommandJournal.begin(commandLine: commandLine)
        defer { journal.end(exitCode: nil, failure: "simulated in safe mode") }
        func live(_ item: UpgradeItem) -> Bool { outcomes[item.token] == nil && !control.isCancelled(item.token) }
        func dropCancelled() {
            for item in items where outcomes[item.token] == nil && control.isCancelled(item.token) {
                outcomes[item.token] = .cancelled
            }
        }

        for item in items {
            item.reporter.phase(simulatedPhase("Preparing"))
            item.reporter.command(commandLine)
            item.reporter.echo("==> Fetching downloads for: \(items.map(\.token).joined(separator: ", "))")
        }
        try? await Task.sleep(for: .milliseconds(1200))
        // Downloads side by side, each at its own pace.
        for item in items { item.reporter.phase(simulatedPhase("Downloading")) }
        for step in 1...80 {
            try? await Task.sleep(for: .milliseconds(90))
            dropCancelled()
            for (index, item) in items.enumerated() where live(item) {
                let pace = 1 + Double(index % 3) * 0.6
                item.reporter.progress(min(1, Double(step) / 80 * pace) * 0.85)
            }
        }
        for item in items where live(item) {
            item.reporter.echo("✔︎ \(item.kind == .cask ? "Cask" : "Bottle") \(item.token) (1.0)  Verified")
            item.reporter.phase(simulatedPhase("Waiting to install"))
        }
        // Installs one after another.
        for item in items {
            dropCancelled()
            guard live(item) else { continue }
            item.reporter.echo("==> Upgrading \(item.token)")
            item.reporter.phase(simulatedPhase("Installing"))
            item.reporter.progress(0.88)
            try? await Task.sleep(for: .milliseconds(900))
            item.reporter.phase(simulatedPhase(item.kind == .cask ? "Moving to Applications" : "Setting up"))
            item.reporter.progress(0.93)
            try? await Task.sleep(for: .milliseconds(700))
            item.reporter.phase(simulatedPhase("Finishing"))
            item.reporter.progress(0.99)
            outcomes[item.token] = success ? .succeeded : .failed(SafeMode.refusal)
            // As Homebrew's success line does: the app's row finishes while the others still install.
            if success { control.reportUpgraded(item.token) }
        }
        if success {
            for item in items where outcomes[item.token]?.isSucceeded == true {
                item.reporter.output("Safe mode: nothing was installed.", stream: .info)
            }
        }
        return outcomes
    }
}

/// A phase name in the shown language, as Homebrew's output parser reports it (BrewEngine's catalog).
nonisolated private func simulatedPhase(_ name: String) -> String {
    let bundle = Bundle.main.url(forResource: "HopperyKit_BrewEngine", withExtension: "bundle").flatMap(Bundle.init(url:))
    return bundle?.localizedString(forKey: name, value: name, table: nil) ?? name
}

nonisolated private struct ReadOnlyLeftovers: LeftoverService {
    let base: any LeftoverService
    func scan(bundleIdentifier: String?, appName: String, declaredPaths: [String]) async -> [LeftoverItem] {
        await base.scan(bundleIdentifier: bundleIdentifier, appName: appName, declaredPaths: declaredPaths)
    }
    func moveToTrash(_ items: [LeftoverItem], bundleIdentifier: String?, appName: String,
                     reporter: OperationReporter) async throws { throw SafeMode.refusal }
}

/// The background items as they are (a Debug build registers none), and an Uninstall Hoppery that removes nothing.
nonisolated private struct SafeModeSystem: SystemIntegrating {
    let base: any SystemIntegrating
    func status(of item: BackgroundItem) -> BackgroundItemStatus { base.status(of: item) }
    func register(_ item: BackgroundItem) throws { try base.register(item) }
    func unregister(_ item: BackgroundItem) async throws { try await base.unregister(item) }
    func openLoginItemsSettings() { base.openLoginItemsSettings() }
    var selfUninstaller: any SelfUninstalling { SimulatedSelfUninstaller() }

    /// Played (`-debugAppManagement`): the check opens files in other apps, which a safe-mode run doesn't.
    func appManagementStatus(trying apps: [URL]) async -> AppManagementStatus {
        switch LaunchOptions.appManagement {
        case "allowed": .allowed
        case "notAllowed": .notAllowed
        default: .cannotTell
        }
    }

    func openAppManagementSettings() async { await base.openAppManagementSettings() }

    /// Played (`-debugAppData`): the check reads other apps' data, which a safe-mode run doesn't.
    func appDataAccessStatus() async -> AppDataAccessStatus {
        switch LaunchOptions.appData {
        case "allowed": .allowed
        case "notAllowed": .notAllowed
        default: .cannotTell
        }
    }

    var appDataNeedsFullDiskAccess: Bool {
        LaunchOptions.appDataNeedsFullDiskAccess ?? AppDataAccessProbe.needsFullDiskAccess
    }
}

/// Plays Uninstall Hoppery without touching anything: every step is listed and takes a moment, and the last one
/// (moving Hoppery to the Trash) is refused, so the sheet's running, done and failed rows and Try Again can be
/// looked at. The app never quits from here.
nonisolated private struct SimulatedSelfUninstaller: SelfUninstalling {
    func plan() async -> [SelfUninstallStep] { SelfUninstallStep.allCases }
    func perform(_ step: SelfUninstallStep) async throws {
        try await Task.sleep(for: .milliseconds(900))
        if step == .application { throw SafeMode.refusal }
    }
}
#endif
