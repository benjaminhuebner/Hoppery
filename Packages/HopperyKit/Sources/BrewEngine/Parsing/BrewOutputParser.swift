//
//  BrewOutputParser.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.08.26.
//

import BrewCore
import Foundation

/// Turns live Homebrew/zerobrew terminal output into phases, progress and a readable log. Downloads fill
/// `0…downloadShare` and install steps the rest; progress never goes back and stays below 1 until the caller confirms
/// success. Progress-bar frames aren't logged; each download is logged once with its final state.
struct BrewOutputParser: Sendable {
    enum Tool: String, Sendable, Hashable {
        case homebrew, zerobrew

        var sourceKind: SourceKind {
            switch self {
            case .homebrew: .homebrew
            case .zerobrew: .zerobrew
            }
        }
    }

    enum Activity: String, Sendable, Hashable {
        case install, upgrade, uninstall, maintenance
    }

    enum Event: Hashable, Sendable {
        case log(String, LogLine.Stream)
        case phase(String)
        case progress(Double)
    }

    /// Share of the progress bar used by downloads.
    static let downloadShare = 0.85

    /// Phase names as operations show them, without an ellipsis (the views add one).
    enum Phase {
        static let downloading = String(localized: "Downloading", bundle: #bundle)
        static let verifying = String(localized: "Verifying", bundle: #bundle)
        static let extracting = String(localized: "Extracting", bundle: #bundle)
        static let unpacking = String(localized: "Unpacking", bundle: #bundle)
        static let settingUp = String(localized: "Setting up", bundle: #bundle)
        static let removing = String(localized: "Removing", bundle: #bundle)
        static let installing = String(localized: "Installing", bundle: #bundle)
        static let quittingApp = String(localized: "Quitting app", bundle: #bundle)
        static let removingAppData = String(localized: "Removing app data", bundle: #bundle)
        static let cleaningUp = String(localized: "Cleaning up", bundle: #bundle)
        static let preparing = String(localized: "Preparing", bundle: #bundle)
        static let installingDependencies = String(localized: "Installing what it needs", bundle: #bundle)
        static let movingToApplications = String(localized: "Moving to Applications", bundle: #bundle)
        static let finishing = String(localized: "Finishing", bundle: #bundle)
        static let checkingForUpdates = String(localized: "Checking for updates", bundle: #bundle)
        static let settingUpZerobrew = String(localized: "Setting up zerobrew", bundle: #bundle)
        static let waitingToInstall = String(localized: "Waiting to install", bundle: #bundle)
        static let cancelling = String(localized: "Cancelling", bundle: #bundle)
    }

    let tool: Tool
    let activity: Activity
    private(set) var phase: String?
    private(set) var progress: Double?
    /// `Error:` lines without the prefix, in order.
    private(set) var errorLines: [String] = []
    /// The most recent logged lines (trimmed), used for error mapping.
    private(set) var recentLines: [String] = []

    private var items: [String: Item] = [:]
    private var pendingFrames: [(key: String, text: String)] = []
    private var floor: Double = 0
    private var expectedPackages: Int?
    private var lastLogged: String?
    /// Frame lines arrived since the last phase/progress update (recomputed at the end of a frame).
    private var needsRefresh = false
    /// Final frames already logged (indicatif keeps redrawing finished bars until all are done).
    private var loggedFinals: Set<String> = []
    /// Bottles to pour (dependencies + the package) once Homebrew lists the dependencies, and how many were poured.
    private var expectedPours: Int?
    private var pours = 0
    private static let recentLimit = 80

    init(tool: Tool, activity: Activity) {
        self.tool = tool
        self.activity = activity
    }

    init(tool: Tool, action: PackageAction) {
        let activity: Activity = switch action {
        case .install, .adopt: .install
        case .upgrade: .upgrade
        case .uninstall, .uninstallRemovingData: .uninstall
        }
        self.init(tool: tool, activity: activity)
    }

    /// Past the point of no return a cancel must let the command finish: an interrupt could leave the package removed
    /// or half-installed (Homebrew doesn't roll back on interrupts, zerobrew never does). Uninstalls always are;
    /// Homebrew from the install steps (floor ≥ 0.86); zerobrew once it unpacks.
    var isCommitted: Bool {
        if activity == .uninstall { return true }
        if floor >= 0.86 { return true }
        return tool == .zerobrew && items.values.contains { $0.stage >= .unpacking }
    }

    // MARK: - Feeding

    mutating func consume(_ line: ProcessLine) -> [Event] {
        var events: [Event] = []
        let text = Self.trimTrailing(line.text)
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let stream: LogLine.Stream = line.stream == .stderr ? .stderr : .stdout

        if let frame = parseFrame(text) {
            handle(frame, stream: stream, into: &events)
            // Multi-line frames end their inner lines with "\n" and the last one with a redraw; recomputing only
            // then keeps a frame that lists finished downloads first from overshooting.
            needsRefresh = true
            if line.isRedraw { refresh(into: &events) }
        } else {
            refresh(into: &events)
            flushPendingFrames(into: &events)
            handleLine(text, stream: stream, into: &events)
        }
        return events
    }

    /// Recomputes phase and progress from the frame lines seen so far. `consume` does this only at a frame's last
    /// line; `UpgradeOutputRouter` calls this for packages whose line wasn't the last.
    mutating func flushFrame() -> [Event] {
        var events: [Event] = []
        refresh(into: &events)
        return events
    }

    /// Call once the process has exited: logs the last frame of downloads that never printed a final state.
    mutating func finish() -> [Event] {
        var events: [Event] = []
        refresh(into: &events)
        flushPendingFrames(into: &events)
        return events
    }

    // MARK: - Frames (progress bars)

    private mutating func handle(_ frame: Frame, stream: LogLine.Stream, into events: inout [Event]) {
        var item = items[frame.key] ?? Item(counts: !(tool == .homebrew && frame.key.hasPrefix("JSON API")))
        if let bytes = frame.bytes {
            item.done = bytes.done
            if let total = bytes.total { item.total = total }
        }
        item.stage = max(item.stage, frame.stage)
        if frame.isFinal {
            item.finished = true
            item.stage = .done
            if let total = item.total { item.done = total }
        }
        items[frame.key] = item

        if frame.isFinal {
            pendingFrames.removeAll { $0.key == frame.key }
            if loggedFinals.insert(frame.display).inserted {
                log(frame.display, stream: stream, into: &events)
                if frame.failed { errorLines.append(frame.display) }
            }
        } else if let index = pendingFrames.firstIndex(where: { $0.key == frame.key }) {
            pendingFrames[index].text = frame.display
        } else {
            pendingFrames.append((frame.key, frame.display))
        }
    }

    private mutating func refresh(into events: inout [Event]) {
        guard needsRefresh else { return }
        needsRefresh = false
        if let phase = phaseFromItems() { setPhase(phase, into: &events) }
        updateProgress(into: &events)
    }

    private mutating func flushPendingFrames(into events: inout [Event]) {
        guard !pendingFrames.isEmpty else { return }
        let frames = pendingFrames
        pendingFrames.removeAll()
        for frame in frames { log(frame.text, stream: .stdout, into: &events) }
    }

    private func phaseFromItems() -> String? {
        let active = items.values.filter { $0.counts && !$0.finished && $0.stage != .done }
        guard let stage = active.map(\.stage).min() else { return nil }
        switch (tool, stage) {
        case (_, .downloading): return Phase.downloading
        case (_, .verifying): return Phase.verifying
        case (.homebrew, .unpacking): return Phase.extracting
        case (_, .unpacking): return Phase.unpacking
        case (_, .linking), (_, .postInstall): return Phase.settingUp
        case (_, .done): return nil
        }
    }

    // MARK: - Regular lines

    private mutating func handleLine(_ text: String, stream: LogLine.Stream, into events: inout [Event]) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        log(text, stream: stream, into: &events)

        if let message = Self.dropPrefix(trimmed, "Error:") ?? Self.dropPrefix(trimmed, "error:") {
            errorLines.append(message)
        } else if trimmed.hasPrefix("curl: (") || trimmed.hasPrefix("sudo: ") || trimmed.hasPrefix("fatal: ") {
            errorLines.append(trimmed)
        }

        let heading: String? = trimmed.hasPrefix("==>")
            ? trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces) : nil
        switch tool {
        case .homebrew: handleBrewLine(trimmed, heading: heading, into: &events)
        case .zerobrew: handleZerobrewLine(heading: heading, into: &events)
        }
    }

    private mutating func handleBrewLine(_ line: String, heading: String?, into events: inout [Event]) {
        // Homebrew waits for the other process itself here (`DownloadLock#lock_or_wait`).
        if line.contains("Waiting for another Homebrew process") {
            setPhase(HomebrewLock.waitingPhase, into: &events)
            return
        }
        if activity == .maintenance { return }
        if line.hasPrefix("Fetching:") {
            setPhase(Phase.downloading, into: &events)
            return
        }
        // Formula uninstall: "Uninstalling /opt/homebrew/Cellar/jq/1.8.1... (24 files, 1.4MB)"
        if heading == nil, line.hasPrefix("Uninstalling /") {
            advance(to: 0.9, phase: Phase.removing, into: &events)
            return
        }
        guard let heading else { return }
        if activity != .uninstall, let dependencies = Self.dependencyCount(inHeading: heading) {
            expectedPours = dependencies + 1
        }
        if activity != .uninstall, heading.hasPrefix("Pouring"), let expectedPours {
            pours += 1
            let fraction = Double(min(pours, expectedPours)) / Double(expectedPours)
            advance(to: 0.86 + 0.1 * fraction, phase: Phase.installing, into: &events)
            return
        }
        if let (phase, floor) = Self.brewHeadingPhase(heading, activity: activity) {
            if let floor { advance(to: floor, phase: phase, into: &events) } else { setPhase(phase, into: &events) }
        }
    }

    /// "Installing dependencies for wget: libunistring, gettext" → 2.
    static func dependencyCount(inHeading heading: String) -> Int? {
        guard heading.hasPrefix("Installing dependencies"), let colon = heading.firstIndex(of: ":") else { return nil }
        let names = heading[heading.index(after: colon)...].split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.count
    }

    /// Phase name and progress floor for a Homebrew `==>` heading.
    private static func brewHeadingPhase(_ heading: String, activity: Activity) -> (String, Double?)? {
        func starts(_ prefix: String) -> Bool { heading.hasPrefix(prefix) }

        if activity == .uninstall {
            if starts("Quitting application") { return (Phase.quittingApp, 0.15) }
            if starts("Uninstalling") { return (Phase.removing, 0.3) }
            if starts("Backing") { return (Phase.removing, 0.4) }
            if starts("Zapping") { return (Phase.removingAppData, 0.7) }
            if starts("Trashing files") || starts("Removing files") || starts("Removing directories") {
                return (Phase.removingAppData, 0.75)
            }
            if starts("Unlinking") || starts("Removing") { return (Phase.removing, 0.5) }
            if starts("Purging files") { return (Phase.cleaningUp, 0.9) }
            return nil
        }

        if starts("Downloading Homebrew API data") || starts("Auto-updating Homebrew") || starts("Updating Homebrew") {
            return (Phase.preparing, nil)
        }
        if heading.range(of: #"^Upgrading \d+ outdated"#, options: .regularExpression) != nil {
            return (Phase.preparing, nil)
        }
        if starts("Fetching") || starts("Downloading") { return (Phase.downloading, nil) }
        if starts("Verifying") { return (Phase.verifying, 0.86) }
        if starts("Installing dependencies") || heading.range(of: #"^Installing \S+ dependenc"#, options: .regularExpression) != nil {
            return (Phase.installingDependencies, 0.86)
        }
        if starts("Quitting application") { return (Phase.quittingApp, nil) }
        if starts("Running installer for") || starts("Installing") || starts("Pouring") || starts("Upgrading") {
            return (Phase.installing, 0.88)
        }
        if starts("Backing") || starts("Removing App") || starts("Uninstalling") || starts("Unlinking") {
            return (Phase.installing, 0.9)
        }
        if starts("Moving App") { return (Phase.movingToApplications, 0.93) }
        if starts("Moving") { return (Phase.installing, 0.93) }
        if starts("Linking") { return (Phase.settingUp, 0.94) }
        if starts("Purging files") || starts("Running `brew cleanup") || starts("`brew cleanup` has not been run")
            || starts("Caveats") || starts("Summary") {
            return (Phase.finishing, 0.97)
        }
        return nil
    }

    private mutating func handleZerobrewLine(heading: String?, into events: inout [Event]) {
        guard let heading else { return }
        func starts(_ prefix: String) -> Bool { heading.hasPrefix(prefix) }

        if starts("Installed ") || starts("Upgraded ") || starts("Initialization complete")
            || starts("Refreshed the formula index") || starts("All packages are up to date") {
            if activity != .maintenance { advance(to: 0.99, phase: Phase.finishing, into: &events) }
        } else if starts("Resolving dependencies") {
            if let count = Self.firstInteger(in: heading) { expectedPackages = count }
            setPhase(Phase.preparing, into: &events)
        } else if starts("Downloading and installing") {
            setPhase(Phase.downloading, into: &events)
        } else if starts("Installing casks") {
            advance(to: 0.5, phase: Phase.installing, into: &events)
        } else if starts("Installing") {
            setPhase(Phase.preparing, into: &events)
        } else if starts("Checking for outdated") {
            setPhase(Phase.checkingForUpdates, into: &events)
        } else if starts("Upgrading") {
            setPhase(Phase.downloading, into: &events)
        } else if starts("Uninstalling") {
            advance(to: 0.5, phase: Phase.removing, into: &events)
        } else if starts("Initializing zerobrew") {
            setPhase(Phase.settingUpZerobrew, into: &events)
        }
    }

    // MARK: - Progress & phase

    private mutating func advance(to newFloor: Double, phase: String, into events: inout [Event]) {
        floor = max(floor, newFloor)
        setPhase(phase, into: &events)
        updateProgress(into: &events)
    }

    private mutating func setPhase(_ text: String, into events: inout [Event]) {
        guard text != phase else { return }
        phase = text
        events.append(.phase(text))
    }

    private mutating func updateProgress(into events: inout [Event]) {
        guard let candidate = computedProgress() else { return }
        let value = min(max(candidate, progress ?? 0), 0.99)
        if let progress, value - progress < 0.002 { return }
        progress = value
        events.append(.progress(value))
    }

    private func computedProgress() -> Double? {
        switch tool {
        case .homebrew:
            let download = Self.downloadFraction(items.values.filter(\.counts))
            guard download != nil || floor > 0 else { return nil }
            return max(floor, (download ?? 0) * Self.downloadShare)

        case .zerobrew:
            guard !items.isEmpty else { return floor > 0 ? floor : nil }
            let denominator = Double(max(expectedPackages ?? 0, items.count))
            let sum = items.values.map(Self.zerobrewItemFraction).reduce(0, +)
            return max(floor, sum / denominator)
        }
    }

    /// Byte-weighted completion of all downloads. Items whose size isn't known yet weigh as much as an
    /// average sized item, so a finished 50 KB manifest doesn't read as "everything downloaded".
    /// Nil until at least one size is known or everything finished.
    private static func downloadFraction(_ items: [Item]) -> Double? {
        guard !items.isEmpty else { return nil }
        let sizes = items.compactMap { item -> Double? in
            guard let total = item.total, total > 0 else { return nil }
            return total
        }
        if sizes.isEmpty { return items.allSatisfy(\.finished) ? 1 : nil }
        let averageSize = sizes.reduce(0, +) / Double(sizes.count)
        var done: Double = 0
        var total: Double = 0
        for item in items {
            let weight = item.total.flatMap { $0 > 0 ? $0 : nil } ?? averageSize
            total += weight
            if item.finished {
                done += weight
            } else if let size = item.total, size > 0 {
                done += min(item.done, size)
            }
        }
        return total > 0 ? done / total : nil
    }

    private static func zerobrewItemFraction(_ item: Item) -> Double {
        switch item.stage {
        case .downloading:
            guard let total = item.total, total > 0 else { return 0 }
            return downloadShare * min(item.done / total, 1)
        case .verifying: return 0.86
        case .unpacking: return 0.88
        case .linking: return 0.93
        case .postInstall: return 0.97
        case .done: return 1
        }
    }

    // MARK: - Logging

    private mutating func log(_ text: String, stream: LogLine.Stream, into events: inout [Event]) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed != lastLogged else { return }
        lastLogged = trimmed
        events.append(.log(text, stream))
        recentLines.append(trimmed)
        if recentLines.count > Self.recentLimit { recentLines.removeFirst(recentLines.count - Self.recentLimit) }
    }

    // MARK: - Helpers

    static func dropPrefix(_ line: String, _ prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    }

    private static func firstInteger(in text: String) -> Int? {
        guard let range = text.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(text[range])
    }

    private static func trimTrailing(_ text: String) -> String {
        var view = Substring(text)
        while let last = view.last, last.isWhitespace { view = view.dropLast() }
        return String(view)
    }
}
