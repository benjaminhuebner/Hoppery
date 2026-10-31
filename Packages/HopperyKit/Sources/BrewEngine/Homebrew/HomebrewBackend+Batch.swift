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

    private func upgradeTogether(_ items: [UpgradeItem], kind: PackageKind, control: UpgradeControl,
                                 session: UpgradeSession) async -> [String: UpgradeOutcome] {
        var outcomes: [String: UpgradeOutcome] = [:]
        var valid: [UpgradeItem] = []
        for item in items {
            // Outcomes are keyed by the token as given, so it has to be valid as it is (not only once trimmed).
            if (try? PackageToken.validated(item.token)) == item.token {
                valid.append(item)
            } else {
                outcomes[item.token] = .failed(BrewError.unsupported("Couldn’t use “\(item.token)” because it isn’t a valid name."))
            }
        }
        let path: String
        do {
            path = try requirePath()
        } catch {
            for item in valid { outcomes[item.token] = .failed(error) }
            return outcomes
        }
        for item in valid { item.reporter.phase("Preparing") }

        // Casks whose caveats say to reinstall instead (e.g. libreoffice-language-pack) skip `brew upgrade`.
        var reinstalls: [String: [String]] = [:]
        if kind == .cask {
            reinstalls = await reinstallOnlyCasks(valid.map(\.token), path: path)
            for item in valid where reinstalls[item.token] != nil {
                item.reporter.info("Homebrew can’t update \(TapName.shortName(item.token)) in place, so Hoppery installs it again.")
                item.reporter.phase("Waiting to install")
            }
        }

        var pending = valid.filter { reinstalls[$0.token] == nil }
        var attempt = 0
        var waited = Duration.zero
        // A package that failed for an unrecognized reason: Homebrew is asked to check itself afterwards.
        var unexplained: UpgradeItem?
        while !pending.isEmpty {
            for item in pending where control.isCancelled(item.token) { outcomes[item.token] = .cancelled }
            pending.removeAll { outcomes[$0.token] != nil }
            guard !pending.isEmpty else { break }

            let run = await runUpgrade(pending, kind: kind, path: path, control: control, session: session)
            let outdated = await stillOutdated(pending.map(\.token), kind: kind, path: path)
            var waitForLock: [UpgradeItem] = []
            for item in pending {
                guard let lane = run.result.lane(item.token) else { continue }
                // Without Homebrew's JSON, a package it reported done (and the run's exit status) are all there is.
                let reportedDone = lane.reportedUpgraded && lane.parser.errorLines.isEmpty
                let upgraded = outdated.map { !Self.contains($0, item.token) } ?? (run.exitCode == 0 || reportedDone)
                if upgraded {
                    outcomes[item.token] = .succeeded
                } else if lane.cancelHonored {
                    outcomes[item.token] = .cancelled
                } else if let error = run.launchError {
                    outcomes[item.token] = .failed(error)
                } else if run.result.wasInterrupted(lane) {
                    outcomes[item.token] = control.isCancelled(item.token) ? .cancelled : .interrupted
                } else if kind == .cask,
                          let arguments = HomebrewReinstall.suggestion(in: lane.parser.recentLines + lane.parser.errorLines,
                                                                       token: item.token) {
                    item.reporter.info("Homebrew couldn’t update \(lane.name) in place, so Hoppery installs it again.")
                    reinstalls[item.token] = arguments
                } else if HomebrewLock.isLockError(lines: run.result.errorLines(of: lane)) {
                    waitForLock.append(item)
                } else if reportedDone {
                    // Its operation already finished as updated; this turns it into a failure.
                    outcomes[item.token] = .failed(BrewError.commandFailed(
                        command: run.commandLine, exitCode: run.exitCode ?? 0,
                        message: "Couldn’t finish updating it. Try again."))
                } else {
                    outcomes[item.token] = .failed(run.result.failure(of: lane, exitCode: run.exitCode ?? 1,
                                                                      command: run.commandLine))
                    if unexplained == nil,
                       BrewOutputParser.needsHealthCheck(errorLines: run.result.errorLines(of: lane),
                                                         otherLines: lane.parser.recentLines, tool: .homebrew) {
                        unexplained = item
                    }
                }
            }
            guard !waitForLock.isEmpty else { break }
            guard let delay = lockWait.delay(after: attempt, waited: waited) else {
                for item in waitForLock {
                    guard let lane = run.result.lane(item.token) else { continue }
                    outcomes[item.token] = .failed(run.result.failure(of: lane, exitCode: run.exitCode ?? 1,
                                                                      command: run.commandLine))
                }
                break
            }
            for item in waitForLock { Self.reportWaiting(item.reporter, firstTime: attempt == 0) }
            await waitForLockRelease(delay, items: waitForLock, control: control)
            waited += delay
            attempt += 1
            pending = waitForLock
        }

        // Reinstalls run one at a time after the batch, each as its own command.
        for item in valid {
            guard let arguments = reinstalls[item.token], outcomes[item.token] == nil else { continue }
            outcomes[item.token] = await reinstall(item, arguments: arguments, path: path, control: control,
                                                   session: session)
        }
        // Repairs what it safely can for the next try; no retry here, the other outcomes are final.
        if let unexplained, !Task.isCancelled {
            _ = await repairAfterFailure(reporter: unexplained.reporter)
        }
        return outcomes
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

    private func reinstall(_ item: UpgradeItem, arguments: [String], path: String, control: UpgradeControl,
                           session: UpgradeSession) async -> UpgradeOutcome {
        if control.isCancelled(item.token) { return .cancelled }
        let command = command(arguments, at: path, pty: true)
        let task = Task<Void, any Error> {
            try await runWaitingForLock(command, parser: { BrewOutputParser(tool: .homebrew, activity: .upgrade) },
                                        token: item.token, reporter: item.reporter)
        }
        session.begin(task, for: item.token)
        defer { session.end() }
        if control.isCancelled(item.token) { task.cancel() }
        do {
            try await task.value
            item.reporter.progress(1)
            control.reportUpgraded(item.token)
            return .succeeded
        } catch where error.isCancellation {
            return .cancelled
        } catch {
            return .failed(error)
        }
    }
}

// MARK: - Reinstalling instead of upgrading

/// Casks `brew upgrade` can't update, for which Homebrew names `brew reinstall` instead: in their caveats
/// ("… cannot be upgraded, instead use: brew reinstall --cask libreoffice-language-pack"), or when the installed cask
/// file can't be loaded ("… To fix this, run: brew reinstall --cask --force x"). Only the command is read.
enum HomebrewReinstall {
    nonisolated(unsafe) private static let command = #/brew reinstall((?: --[a-z-]+)*) ([A-Za-z0-9@._+\-/]+)/#

    /// The arguments for `brew reinstall` when one of `lines` names that command for `token`; only `--force` of
    /// the options Homebrew suggests is kept.
    static func suggestion(in lines: [String], token: String) -> [String]? {
        let short = BrewOutputParser.displayName(token)
        for line in lines {
            for match in line.matches(of: command) {
                let name = String(match.output.2)
                guard name == token || BrewOutputParser.displayName(name) == short else { continue }
                let force = match.output.1.split(separator: " ").contains("--force")
                return ["reinstall", "--cask"] + (force ? ["--force"] : []) + [token]
            }
        }
        return nil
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
