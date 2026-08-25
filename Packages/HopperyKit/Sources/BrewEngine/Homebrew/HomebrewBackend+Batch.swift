//
//  HomebrewBackend+Batch.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.08.26.
//

import BrewCore
import Foundation
import Synchronization

// MARK: - Updates started together

extension HomebrewBackend {
    /// One `brew upgrade --cask a b c` (and one `brew upgrade --formula …`) for all of them: Homebrew downloads in
    /// parallel and installs one after another; `UpgradeOutputRouter` gives each package its own output and progress.
    ///
    /// Which packages were upgraded is read from `brew outdated --json=v2` afterwards, never from the output.
    /// - A package that hit a lock error runs again once the other Homebrew process is done.
    /// - A cask Homebrew can't upgrade in place is reinstalled after the run (`HomebrewReinstall`).
    /// - A cancel drops its package; packages that lost their turn because of it come back as `.interrupted`.
    public func upgrade(_ items: [UpgradeItem], control: UpgradeControl) async -> [String: UpgradeOutcome] {
        let session = UpgradeSession()
        control.setHandler { token in session.cancel(token) }
        defer { control.setHandler(nil) }
        return await withTaskCancellationHandler {
            var outcomes: [String: UpgradeOutcome] = [:]
            for kind in [PackageKind.cask, .formula] {
                let group = items.filter { $0.kind == kind }
                guard !group.isEmpty else { continue }
                let result = await upgradeTogether(group, kind: kind, control: control, session: session)
                outcomes.merge(result) { _, new in new }
            }
            return outcomes
        } onCancel: {
            for item in items { control.cancel(item.token) }
        }
    }

    /// The arguments of a batch's command line, e.g. `brew upgrade --cask firefox rectangle`.
    public static func upgradeArguments(_ tokens: [String], kind: PackageKind) -> [String] {
        ["upgrade", flag(for: kind)] + tokens
    }

    // MARK: The run

    private struct Run {
        let result: UpgradeOutputRouter.Result
        /// Nil when the process was stopped or didn't start.
        let exitCode: Int32?
        /// Why the process couldn't run at all.
        let launchError: (any Error)?
        let commandLine: String
    }

    private func runUpgrade(_ items: [UpgradeItem], kind: PackageKind, path: String, control: UpgradeControl,
                            session: UpgradeSession) async -> Run {
        let command = command(Self.upgradeArguments(items.map(\.token), kind: kind), at: path, pty: true)
        for item in items { item.reporter.command(command.shortDisplayString) }
        let process = ProcessHandle()
        let router = UpgradeOutputRouter(items: items, stop: { process.stop() },
                                         onUpgraded: { token in control.reportUpgraded(token) })
        let executor = self.executor
        let task = Task {
            try await executor.stream(command) { line in router.consume(line) }
        }
        process.attach(task)
        // Cancels that arrived before the process started apply now.
        session.begin(router)
        var exitCode: Int32?
        var launchError: (any Error)?
        do {
            exitCode = try await task.value.exitCode
        } catch where error.isCancellation {
            exitCode = nil
        } catch {
            launchError = error
        }
        session.end()
        router.finish()
        return Run(result: router.result, exitCode: exitCode, launchError: launchError,
                   commandLine: command.shortDisplayString)
    }

    /// Which of `tokens` Homebrew still lists as outdated, or nil when it couldn't tell. `--greedy-auto-updates`
    /// keeps a self-updating cask whose upgrade failed in the list.
    private func stillOutdated(_ tokens: [String], kind: PackageKind, path: String) async -> Set<String>? {
        var arguments = ["outdated", "--json=v2"]
        arguments += kind == .cask ? ["--greedy-auto-updates", "--cask"] : ["--formula"]
        // Outdated named packages make the exit status 1; the JSON is what counts.
        guard let result = try? await runQuery(command(arguments + tokens, at: path)),
              let response = try? HomebrewOutdatedResponse.decode(result.stdout) else { return nil }
        return Set((kind == .cask ? response.casks : response.formulae).map(\.name))
    }

    /// Whether `names` (as `brew outdated` prints them: short tokens for casks, full names for tap formulae)
    /// contains `token`.
    static func contains(_ names: Set<String>, _ token: String) -> Bool {
        names.contains(token) || names.contains(BrewOutputParser.displayName(token))
    }

    /// Casks whose caveats tell to reinstall them instead of upgrading, with the reinstall arguments.
    private func reinstallOnlyCasks(_ tokens: [String], path: String) async -> [String: [String]] {
        guard let result = try? await runQuery(command(["info", "--json=v2", "--cask"] + tokens, at: path)),
              let response = try? HomebrewInfoResponse.decode(result.stdout) else { return [:] }
        var reinstalls: [String: [String]] = [:]
        for cask in response.casks {
            guard let caveats = cask.caveats,
                  let token = tokens.first(where: { $0 == cask.token || BrewOutputParser.displayName($0) == cask.token }),
                  let arguments = HomebrewReinstall.suggestion(in: caveats.components(separatedBy: .newlines),
                                                               token: token) else { continue }
            reinstalls[token] = arguments
        }
        return reinstalls
    }

    /// Waits before packages run again after a lock error. Ends early once all of them were cancelled.
    private func waitForLockRelease(_ delay: Duration, items: [UpgradeItem], control: UpgradeControl) async {
        var left = delay
        while left > .zero, !items.allSatisfy({ control.isCancelled($0.token) }) {
            let step = min(left, .seconds(1))
            do { try await lockWait.sleep(step) } catch { return }
            left -= step
        }
    }
}

// MARK: - Cancel plumbing

/// The process of a run, to stop it from the router. A stop that comes before the task exists is kept for it.
private final class ProcessHandle: Sendable {
    private let state = Mutex<(task: Task<ProcessResult, any Error>?, stopRequested: Bool)>((nil, false))

    func attach(_ task: Task<ProcessResult, any Error>) {
        let stop = state.withLock { state -> Bool in
            state.task = task
            return state.stopRequested
        }
        if stop { task.cancel() }
    }

    func stop() {
        let task = state.withLock { state -> Task<ProcessResult, any Error>? in
            state.stopRequested = true
            return state.task
        }
        task?.cancel()
    }
}

/// Where a cancel goes while `upgrade(_:control:)` runs: to the router of the running `brew upgrade`, or to the
/// reinstall that runs for the package. Cancels for packages that haven't started stay in `UpgradeControl`.
private final class UpgradeSession: Sendable {
    private enum Target {
        case router(UpgradeOutputRouter)
        case reinstall(String, Task<Void, any Error>)
    }
    private struct State {
        var target: Target?
        var cancelled: [String] = []
    }
    private let state = Mutex(State())

    func cancel(_ token: String) {
        let target = state.withLock { state -> Target? in
            state.cancelled.append(token)
            return state.target
        }
        switch target {
        case .router(let router): router.requestCancel(token)
        case .reinstall(let running, let task) where running == token: task.cancel()
        default: break
        }
    }

    /// The router of the run that starts now. Cancels asked for earlier reach it at once.
    func begin(_ router: UpgradeOutputRouter) {
        let earlier = state.withLock { state -> [String] in
            state.target = .router(router)
            return state.cancelled
        }
        for token in earlier { router.requestCancel(token) }
    }

    func begin(_ task: Task<Void, any Error>, for token: String) {
        state.withLock { $0.target = .reinstall(token, task) }
    }

    func end() {
        state.withLock { $0.target = nil }
    }
}
