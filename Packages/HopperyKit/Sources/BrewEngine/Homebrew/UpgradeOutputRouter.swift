//
//  UpgradeOutputRouter.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.08.26.
//

import BrewCore
import Foundation
import Synchronization

/// Splits the output of one `brew upgrade` for several packages into one stream per package, and decides when a
/// cancel may stop it.
///
/// Homebrew first downloads everything in parallel (one progress frame per download, named after its package), then
/// installs the packages one after another, each under "==> Upgrading <token>". A failing package prints
/// "Error: <token>: …" and the run goes on. So a line belongs to the package its frame or error names, else to the
/// package whose section is open, and outside any section to all of them. Each package has its own `BrewOutputParser`;
/// every logged line is recorded once in the console, and the operations only echo it.
///
/// Finishing early: a package is reported done (`UpgradeControl.reportUpgraded`) at its success line, or when its
/// section ends without an error for it. The JSON check after the run still decides.
///
/// Cancelling: during the downloads a cancel stops the process at once. Once a package installs, an interrupt could
/// leave it half replaced (Homebrew rolls back on errors, not on interrupts), so a cancel waits for the next
/// "==> Upgrading" heading; the packages still waiting then run again in a new batch.
final class UpgradeOutputRouter: Sendable {
    enum Stage: Sendable {
        /// Downloading, or downloaded and waiting for its turn.
        case waiting
        /// Its "==> Upgrading" section is open: past the point of no return.
        case installing
        /// Its section is over (whether it worked is decided from JSON afterwards).
        case done
    }

    struct Lane: Sendable {
        let token: String
        /// The short name Homebrew prints for it ("firefox" for "user/tap/firefox").
        let name: String
        let reporter: OperationReporter
        var parser: BrewOutputParser
        var stage: Stage = .waiting
        var inFrame = false
        /// Its cancel was accepted before it began installing.
        var cancelHonored = false
        /// Reported done before the run ended (`UpgradeControl.reportUpgraded`).
        var reportedUpgraded = false
    }

    fileprivate struct State: Sendable {
        var lanes: [Lane]
        /// Lines that belong to no single package.
        var shared = BrewOutputParser(tool: .homebrew, activity: .upgrade)
        var sharedInFrame = false
        /// The lane that lines without an owner go to.
        var current: Int?
        var sawSection = false
        var stopAtNextSection = false
        /// The router stopped the process for a cancel.
        var stopped = false
        /// Packages that just finished, reported once the lock is released.
        var finishedToReport: [String] = []
    }

    private let state: Mutex<State>
    private let stopProcess: @Sendable () -> Void
    private let onUpgraded: @Sendable (String) -> Void

    /// - Parameters:
    ///   - stop: stops the process (cancels its task; `TerminalProcess` interrupts its process group).
    ///   - onUpgraded: a package is done before the run is (see "Finishing early").
    init(items: [UpgradeItem], stop: @escaping @Sendable () -> Void,
         onUpgraded: @escaping @Sendable (String) -> Void = { _ in }) {
        let lanes = items.map { item in
            Lane(token: item.token, name: BrewOutputParser.displayName(item.token), reporter: item.reporter,
                 parser: BrewOutputParser(tool: .homebrew, activity: .upgrade))
        }
        state = Mutex(State(lanes: lanes))
        stopProcess = stop
        self.onUpgraded = onUpgraded
    }

    // MARK: Output

    func consume(_ line: ProcessLine) {
        let (stop, finished) = state.withLock { state in
            let stop = state.consume(line)
            defer { state.finishedToReport.removeAll() }
            return (stop, state.finishedToReport)
        }
        finished.forEach(onUpgraded)
        if stop { stopProcess() }
    }

    /// Call once the process has ended: logs downloads that never printed a final state and closes the last section.
    func finish() {
        state.withLock { state in
            state.endFrame()
            for index in state.lanes.indices {
                let events = state.lanes[index].parser.finish()
                state.deliver(events, to: index)
                if state.lanes[index].stage == .installing { state.lanes[index].stage = .done }
            }
            state.deliverShared(state.shared.finish())
        }
    }

    // MARK: Cancelling

    /// Drops `token` from the run if it hasn't begun installing: at once while downloads run, else at the next
    /// section. A package that installs right now finishes, as a single install does (`StreamedCommand`).
    func requestCancel(_ token: String) {
        let stop = state.withLock { state -> Bool in
            guard let index = state.laneIndex(name: token) else { return false }
            switch state.lanes[index].stage {
            case .done:
                return false
            case .installing:
                state.lanes[index].reporter.info(StreamedCommand.finishingNotice)
                return false
            case .waiting:
                guard !state.lanes[index].cancelHonored else { return false }
                state.lanes[index].cancelHonored = true
                state.lanes[index].reporter.phase("Cancelling")
                if state.stopped { return false }
                if state.sawSection {
                    // Between or during installs: the next section start is the next safe moment.
                    state.stopAtNextSection = true
                    return false
                }
                state.stopped = true
                return true
            }
        }
        if stop { stopProcess() }
    }

    // MARK: Results

    struct Result: Sendable {
        let lanes: [Lane]
        let shared: BrewOutputParser
        /// The router stopped the process for a cancel; packages still waiting then didn't run.
        let stopped: Bool

        func lane(_ token: String) -> Lane? { lanes.first { $0.token == token } }

        /// The package didn't get its turn because the run was stopped for another one's cancel.
        func wasInterrupted(_ lane: Lane) -> Bool {
            stopped && lane.stage == .waiting && !lane.cancelHonored
        }

        /// Error lines that explain the package's failure: its own, or the run's when it has none.
        func errorLines(of lane: Lane) -> [String] {
            lane.parser.errorLines.isEmpty ? shared.errorLines : lane.parser.errorLines
        }

        /// The friendly error for a package that wasn't upgraded.
        func failure(of lane: Lane, exitCode: Int32, command: String) -> BrewError {
            let parser = lane.parser.errorLines.isEmpty ? shared : lane.parser
            return parser.failure(exitCode: exitCode, command: command, token: lane.token)
        }
    }

    var result: Result {
        state.withLock { Result(lanes: $0.lanes, shared: $0.shared, stopped: $0.stopped) }
    }
}

// MARK: - Routing

fileprivate extension UpgradeOutputRouter.State {
    /// Feeds one line to its owner. Returns true when the process has to be stopped now.
    mutating func consume(_ line: ProcessLine) -> Bool {
        let trimmed = line.text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }

        if let key = UpgradeOutputRouterProbe.frameKey(line.text) {
            let target = UpgradeOutputRouterProbe.packageName(frameKey: key).flatMap(laneIndex(name:)) ?? current
            feed(line, to: target)
            if let target { lanes[target].inFrame = true } else { sharedInFrame = true }
            // The frame's last line: every package that got one of its lines recomputes now.
            if line.isRedraw { endFrame() }
            return false
        }
        endFrame()

        if trimmed.hasPrefix("==>") {
            let heading = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
            if let name = UpgradeOutputRouterProbe.sectionName(heading) {
                if beginSection(laneIndex(name: name)) {
                    // Stopped before this package began: the heading is all it printed.
                    CommandJournal.output(line.text)
                    return true
                }
            } else if let index = laneIndex(name: heading) {
                // "==> firefox": its caveats, listed after every install.
                endSection()
                current = index
            } else if UpgradeOutputRouterProbe.isRunHeading(heading) {
                endSection()
                current = nil
            }
        }
        let owner = UpgradeOutputRouterProbe.ownerName(trimmed).flatMap(laneIndex(name:)) ?? current
        feed(line, to: owner)
        // A formula upgraded as another one's dependency prints its line in that one's section.
        if let name = UpgradeOutputRouterProbe.upgradedName(trimmed), let index = laneIndex(name: name) {
            markFinished(index)
        }
        return false
    }

    /// Reports a package done unless it has an error line of its own (then only the JSON check decides).
    mutating func markFinished(_ index: Int) {
        guard !lanes[index].reportedUpgraded, !lanes[index].cancelHonored,
              lanes[index].parser.errorLines.isEmpty else { return }
        lanes[index].reportedUpgraded = true
        finishedToReport.append(lanes[index].token)
    }

    /// A package's install begins. Returns true when a cancel waits for this moment.
    mutating func beginSection(_ index: Int?) -> Bool {
        endSection()
        if stopAtNextSection {
            stopAtNextSection = false
            stopped = true
            current = nil
            return true
        }
        sawSection = true
        current = index
        if let index { lanes[index].stage = .installing }
        // Their downloads are done; Homebrew installs them in turn.
        for other in lanes.indices where lanes[other].stage == .waiting && !lanes[other].cancelHonored {
            lanes[other].reporter.phase("Waiting to install")
        }
        return false
    }

    mutating func endSection() {
        for index in lanes.indices where lanes[index].stage == .installing {
            lanes[index].stage = .done
            lanes[index].reporter.phase("Finishing")
            // Its install steps ran through without an error for it.
            markFinished(index)
        }
    }

    mutating func endFrame() {
        for index in lanes.indices where lanes[index].inFrame {
            lanes[index].inFrame = false
            deliver(lanes[index].parser.flushFrame(), to: index)
        }
        if sharedInFrame {
            sharedInFrame = false
            deliverShared(shared.flushFrame())
        }
    }

    mutating func feed(_ line: ProcessLine, to index: Int?) {
        if let index {
            deliver(lanes[index].parser.consume(line), to: index)
        } else {
            deliverShared(shared.consume(line))
        }
    }

    func deliver(_ events: [BrewOutputParser.Event], to index: Int) {
        let reporter = lanes[index].reporter
        for event in events {
            switch event {
            case .log(let text, let stream):
                CommandJournal.output(text, isError: stream == .stderr)
                reporter.echo(text, stream: stream)
            case .phase(let text):
                reporter.phase(text)
            case .progress(let value):
                reporter.progress(value)
            }
        }
    }

    /// Lines of the whole run: every package logs them (the console once); phases reach the packages still
    /// waiting ("Downloading" after "Fetching downloads for: …"). Progress comes only from a package's own downloads.
    func deliverShared(_ events: [BrewOutputParser.Event]) {
        for event in events {
            switch event {
            case .log(let text, let stream):
                CommandJournal.output(text, isError: stream == .stderr)
                for lane in lanes { lane.reporter.echo(text, stream: stream) }
            case .phase(let text):
                for lane in lanes where lane.stage == .waiting && !lane.cancelHonored { lane.reporter.phase(text) }
            case .progress:
                break
            }
        }
    }

    /// The lane for a name as Homebrew prints it: the token itself, or its short name.
    func laneIndex(name: String) -> Int? {
        let short = BrewOutputParser.displayName(name)
        return lanes.firstIndex { $0.token == name } ?? lanes.firstIndex { $0.name == short }
    }
}

/// What a line of `brew upgrade` output says about the package it belongs to.
enum UpgradeOutputRouterProbe {
    private static let parser = BrewOutputParser(tool: .homebrew, activity: .upgrade)

    /// The key of a download frame ("Cask firefox (160.0)"), or nil when the line isn't one.
    static func frameKey(_ text: String) -> String? {
        parser.parseFrame(text)?.key
    }

    /// "Cask firefox (160.0)" → "firefox", "Bottle Manifest jq (1.8.1)" → "jq".
    static func packageName(frameKey key: String) -> String? {
        for type in ["Bottle Manifest ", "Bottle ", "Cask ", "Formula ", "Resource "] where key.hasPrefix(type) {
            let rest = key.dropFirst(type.count)
            let name = rest.split(separator: " ", maxSplits: 1).first.map(String.init) ?? String(rest)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    nonisolated(unsafe) private static let section = #/^Upgrading ([A-Za-z0-9@._+\-/]+)$/#
    nonisolated(unsafe) private static let countedHeading = #/^(?:Upgrading|Reinstalling|Would upgrade) \d+ /#

    /// "Upgrading firefox" → "firefox". Headings with more words ("Upgrading 3 outdated packages:", "Upgrading jq
    /// dependency: oniguruma (6.9.9 -> 6.9.10)") aren't a package's section.
    static func sectionName(_ heading: String) -> String? {
        guard let match = heading.firstMatch(of: section), match.output.1.first?.isNumber == false else { return nil }
        return String(match.output.1)
    }

    /// Headings of the run as a whole: the fetch, the summaries and the dependents check.
    static func isRunHeading(_ heading: String) -> Bool {
        if heading.first?.isNumber == true { return true }  // "2 Pinned casks", "1 Deprecated or disabled package"
        if heading.firstMatch(of: countedHeading) != nil { return true }
        let prefixes = ["Fetching downloads for", "Upgraded ", "Checking for dependents", "Installation times",
                        "No broken dependents", "No currently broken dependents"]
        return prefixes.contains { heading.hasPrefix($0) }
    }

    nonisolated(unsafe) private static let failurePrefix = #/^(?:Error|Warning): ([A-Za-z0-9@._+\-/]+): /#
    nonisolated(unsafe) private static let notUpgrading = #/^(?:Warning: |Error: )?Not upgrading ([A-Za-z0-9@._+\-/]+)[,:]/#
    nonisolated(unsafe) private static let quoted = #/'([A-Za-z0-9@._+\-/]+)'/#
    nonisolated(unsafe) private static let versionChange = #/^([A-Za-z0-9@._+\-/]+) \S+ -> \S+$/#
    nonisolated(unsafe) private static let reinstallCommand = #/^brew reinstall (?:--\S+ )*([A-Za-z0-9@._+\-/]+)$/#
    nonisolated(unsafe) private static let caskUpgraded = #/(?:^|\s)([A-Za-z0-9@._+\-/]+) was successfully upgraded!$/#
    nonisolated(unsafe) private static let kegSummary = #/^(?:\S+\s+)?\S*/Cellar/([A-Za-z0-9@._+\-]+)/[^/\s:]+: \S/#

    /// The package a success line names: "🍺  firefox was successfully upgraded!" or
    /// "🍺  /opt/homebrew/Cellar/jq/1.8.1: 19 files, 1.4MB". The badge is optional (`HOMEBREW_NO_EMOJI`).
    static func upgradedName(_ line: String) -> String? {
        if let match = line.firstMatch(of: caskUpgraded) { return String(match.output.1) }
        if let match = line.firstMatch(of: kegSummary) { return String(match.output.1) }
        return nil
    }

    /// The package a line names as its subject, if any: "Error: firefox: …", "Warning: Not upgrading firefox, …",
    /// "The cask 'firefox' cannot be upgraded as-is" and the `brew reinstall … firefox` line after it,
    /// "firefox 140.0 -> 141.0".
    static func ownerName(_ line: String) -> String? {
        if let match = line.firstMatch(of: failurePrefix) { return String(match.output.1) }
        if let match = line.firstMatch(of: notUpgrading) { return String(match.output.1) }
        if let match = line.firstMatch(of: reinstallCommand) { return String(match.output.1) }
        if let match = line.firstMatch(of: versionChange) { return String(match.output.1) }
        if line.hasPrefix("Error:") || line.hasPrefix("Warning:") || line.hasPrefix("The cask") {
            if let match = line.firstMatch(of: quoted) { return String(match.output.1) }
        }
        return nil
    }
}
