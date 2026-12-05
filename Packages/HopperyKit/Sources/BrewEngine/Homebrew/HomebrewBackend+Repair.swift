//
//  HomebrewBackend+Repair.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.10.26.
//

import BrewCore
import Foundation
import Synchronization

// MARK: - Keeping Homebrew in working order
//
// `brew doctor --json` runs read-only; Hoppery repairs only from its allowlist (`HomebrewDoctor`). Repairs that need
// administrator rights run without a prompt only through the helper; otherwise they wait for "Repair…" in the app.

/// How repairs that need administrator rights run. Live: `AdminRunner`, which uses the helper when it can.
struct AdministratorAccess: Sendable {
    /// Runs a root script; may show the password prompt when the helper can't run it.
    var run: @Sendable (_ script: String, _ prompt: String, _ reporter: OperationReporter) async throws -> Void
    /// The helper runs scripts, so nothing asks (`PrivilegedAccess.runsScriptsWithHelper`).
    var runsWithoutPrompt: @Sendable () -> Bool
    /// A password prompt may appear (the app, never HopperyAgent).
    var isInteractive: @Sendable () -> Bool

    static let live = AdministratorAccess(
        run: { script, prompt, reporter in _ = try await AdminRunner.run(script, prompt: prompt, reporter: reporter) },
        runsWithoutPrompt: { PrivilegedAccess.runsScriptsWithHelper },
        isInteractive: { PrivilegedAccess.isInteractive }
    )

    /// Whether a repair that needs administrator rights runs now: through the helper whenever it can, otherwise only
    /// when the user asked for it in the app (the password prompt is their answer).
    static func mayRun(_ request: HealthCheckRequest, runsWithoutPrompt: Bool, isInteractive: Bool) -> Bool {
        runsWithoutPrompt || (request.allowsAdministratorPrompt && isInteractive)
    }
}

/// When doctor last ran after a failure, and that report until the model takes it (`takeHealthReport`).
final class HomebrewHealthState: Sendable {
    private struct State {
        var lastCheckAfterFailure: ContinuousClock.Instant?
        var pending: HealthReport?
    }
    private let state = Mutex(State())
    /// Failures in a row (an update batch, a retry) ask doctor once.
    static let interval: Duration = .seconds(600)

    /// True, and remembered, when no check after a failure ran within `interval`.
    func beginCheckAfterFailure() -> Bool {
        let now = ContinuousClock.now
        return state.withLock { state in
            if let last = state.lastCheckAfterFailure, now - last < Self.interval { return false }
            state.lastCheckAfterFailure = now
            return true
        }
    }

    func store(_ report: HealthReport) { state.withLock { $0.pending = report } }

    func take() -> HealthReport? {
        state.withLock { state in
            defer { state.pending = nil }
            return state.pending
        }
    }
}

extension HomebrewBackend {
    /// A repair's failure as the Updates notice card shows it (`HealthReport.failed`).
    static let repairFailed = String(localized: "Couldn’t repair Homebrew. Try again later.", bundle: #bundle)

    public func checkHealth(_ request: HealthCheckRequest, reporter: OperationReporter) async -> HealthReport? {
        guard let path = executablePath else { return nil }
        reporter.phase(String(localized: "Checking Homebrew", bundle: #bundle))
        // Without Apple's command line tools `brew doctor` would bring up macOS's install dialog (`DeveloperTools`).
        if await !DeveloperTools.areInstalled(executor: executor) {
            guard await installDeveloperToolsIfAllowed(request, reporter: reporter) else {
                return HealthReport(notices: [.developerToolsMissing], isReadOnly: !request.appliesFixes)
            }
        }
        // Exits 1 when it found something; the JSON is what counts.
        guard let result = try? await runQuery(command(["doctor", "--json"], at: path)),
              let doctor = DoctorReport.decode(result.stdout) else {
            reporter.info(String(localized: "Homebrew’s check gave no report Hoppery can read, so nothing was changed.",
                                 bundle: #bundle))
            return nil
        }
        return await act(on: doctor, request: request, context: .live(brewPath: path), path: path, reporter: reporter)
    }

    /// Repairs and notices for a doctor report (see `HomebrewDoctor`), each finding noted in the console.
    func act(on doctor: DoctorReport, request: HealthCheckRequest, context: HomebrewDoctor.Context, path: String,
             reporter: OperationReporter) async -> HealthReport {
        var report = HealthReport(isReadOnly: !request.appliesFixes)
        if doctor.findings.isEmpty { reporter.info(String(localized: "Homebrew’s check found nothing to repair.",
                                                          bundle: #bundle)) }
        func notice(_ notice: HomebrewNotice) {
            if !report.notices.contains(notice) { report.notices.append(notice) }
        }
        for finding in doctor.findings {
            let headline = finding.headline
            switch HomebrewDoctor.remedy(for: finding, context: context) {
            case .log:
                report.loggedFindings += 1
                reporter.info(String(localized: "Homebrew’s check: \(headline) Left as it is.", bundle: #bundle))
            case .notice(let found):
                notice(found)
                reporter.info(String(localized: "Homebrew’s check: \(headline)", bundle: #bundle))
            case .brew(let arguments, let summary):
                guard request.appliesFixes, !Task.isCancelled else {
                    reporter.info(String(localized: "Homebrew’s check: \(headline) Not repaired now.", bundle: #bundle))
                    continue
                }
                reporter.info(String(localized: "Homebrew’s check: \(headline) Repairing.", bundle: #bundle))
                do {
                    let result = try await runCollectingWaitingForLock(command(arguments, at: path), reporter: reporter)
                    guard result.succeeded else {
                        throw Self.queryFailure(result, command: "brew " + arguments.joined(separator: " "))
                    }
                    report.repaired.append(summary)
                } catch {
                    // The notice card says it once; the reason goes to the console.
                    report.failed.append(Self.repairFailed)
                    reporter.info(String(localized: "Not repaired: \(error.brewMessage)", bundle: #bundle))
                }
            case .administrator(let fix):
                guard request.appliesFixes, !Task.isCancelled else {
                    reporter.info(String(localized: "Homebrew’s check: \(headline) Not repaired now.", bundle: #bundle))
                    continue
                }
                guard AdministratorAccess.mayRun(request, runsWithoutPrompt: administrator.runsWithoutPrompt(),
                                                 isInteractive: administrator.isInteractive()) else {
                    // The user decides when a password is needed: the app shows "Repair…".
                    notice(.repairNeedsPermission)
                    reporter.info(String(localized: "Homebrew’s check: \(headline) This needs your password, so Hoppery asks before repairing it.", bundle: #bundle))
                    continue
                }
                reporter.info(String(localized: "Homebrew’s check: \(headline) Repairing with administrator rights.",
                                     bundle: #bundle))
                do {
                    try await administrator.run(fix.script, String(localized: "Hoppery wants to repair Homebrew’s folders.", bundle: #bundle), reporter)
                    report.repaired.append(fix.summary)
                } catch {
                    notice(.repairNeedsPermission)
                    if !error.isCancellation, (error as? BrewError) != .userCancelled {
                        report.failed.append(Self.repairFailed)
                        reporter.info(String(localized: "Not repaired: \(error.brewMessage)", bundle: #bundle))
                    }
                }
            }
        }
        report.notices.sort { (HomebrewNotice.priority.firstIndex(of: $0) ?? 99) < (HomebrewNotice.priority.firstIndex(of: $1) ?? 99) }
        return report
    }

    /// After an unrecognized failure: asks `brew doctor` (at most once per `HomebrewHealthState.interval`) and repairs
    /// what it safely can, without a prompt. The report waits for the model (`takeHealthReport`).
    /// - Returns: whether something was repaired, so the command is worth running again.
    func repairAfterFailure(reporter: OperationReporter) async -> Bool {
        guard health.beginCheckAfterFailure() else { return false }
        reporter.info(String(localized: "Hoppery asks Homebrew to check itself.", bundle: #bundle))
        guard let report = await checkHealth(HealthCheckRequest(trigger: .afterFailure), reporter: reporter) else {
            return false
        }
        health.store(report)
        return report.repairedSomething
    }

    /// Installs the command line tools when a repair that needs administrator rights may run now
    /// (`AdministratorAccess.mayRun`). - Returns: whether they are installed afterwards.
    private func installDeveloperToolsIfAllowed(_ request: HealthCheckRequest, reporter: OperationReporter) async -> Bool {
        guard request.appliesFixes, !Task.isCancelled,
              AdministratorAccess.mayRun(request, runsWithoutPrompt: administrator.runsWithoutPrompt(),
                                         isInteractive: administrator.isInteractive()) else {
            reporter.info(String(localized: "Apple’s command line tools aren’t installed. Homebrew’s check needs them, so it waits.", bundle: #bundle))
            return false
        }
        do {
            try await installDeveloperTools(reporter: reporter)
            reporter.phase(String(localized: "Checking Homebrew", bundle: #bundle))
            return true
        } catch {
            if !error.isCancellation, (error as? BrewError) != .userCancelled {
                reporter.info(String(localized: "Not installed: \(error.brewMessage)", bundle: #bundle))
            }
            return false
        }
    }

    public func takeHealthReport() -> HealthReport? {
        health.take()
    }

    public func resolveNotice(_ notice: HomebrewNotice, reporter: OperationReporter) async throws -> HealthReport? {
        switch notice {
        case .repairNeedsPermission:
            return await checkHealth(HealthCheckRequest(trigger: .requested, allowsAdministratorPrompt: true),
                                     reporter: reporter)
        case .developerToolsMissing:
            // The user pressed Install…: through the helper or with the password prompt, then the check runs again.
            if await !DeveloperTools.areInstalled(executor: executor) {
                try await installDeveloperTools(reporter: reporter)
            }
            return await checkHealth(HealthCheckRequest(trigger: .requested, allowsAdministratorPrompt: true),
                                     reporter: reporter)
        case .developerToolsOutdated, .xcodeOutdated, .macOSUnsupported, .intelUnsupported:
            throw BrewError.unsupported(String(localized: "Couldn’t change that from Hoppery.", bundle: #bundle))
        }
    }
}
