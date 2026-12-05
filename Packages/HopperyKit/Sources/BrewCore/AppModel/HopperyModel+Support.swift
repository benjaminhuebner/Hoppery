//
//  HopperyModel+Support.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.11.26.
//

import Foundation

extension HopperyModel {
    /// Plain-text diagnostics for Help → Copy Support Information; nothing is sent. The home folder is written as `~`
    /// so the account name stays out.
    public func supportInformation(now: Date = .now) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "Hoppery \(version) (\(build))",
            "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion), "
                + (ShellEnvironment.isAppleSilicon ? "Apple silicon" : "Intel"),
            "",
        ]

        for kind in [SourceKind.homebrew, .zerobrew] {
            let status = managerStatus[kind]
            guard let status, status.isInstalled else {
                lines.append("\(kind.displayName): not installed")
                continue
            }
            var line = "\(kind.displayName) \(status.version ?? "?") at \(Self.homeRelative(status.executablePath ?? "?"))"
            if let updated = status.lastUpdated { line += ", updated \(Self.dayAndTime(updated))" }
            if let blocker = status.blocker { line += ", blocked: \(blocker)" }
            lines.append(line)
        }

        lines.append("Sources: " + sources.map { "\($0.name)\($0.isEnabled ? "" : " (off)")" }.joined(separator: ", "))
        if !taps.isEmpty {
            lines.append("Sources through Homebrew: " + taps.map { "\($0.name)\($0.isTrusted ? "" : " (not trusted)")" }
                .joined(separator: ", "))
        }

        lines.append("")
        lines.append("Expert mode: \(preferences.expertMode ? "on" : "off")")
        lines.append("Automatic updates: apps \(preferences.autoUpdateApps ? "on" : "off"), Homebrew \(preferences.updatesAutomatically(.homebrew) ? "on" : "off"), zerobrew \(preferences.updatesAutomatically(.zerobrew) ? "on" : "off"), schedule: \(preferences.updateFrequency.rawValue)")
        lines.append("Administrator rights: \(preferences.adminAccess.rawValue), helper \(backgroundItems[.helper].map { "\($0)" } ?? "unknown"), password kept \(helperHasPassword.map { $0 ? "yes" : "no" } ?? "unknown")")
        lines.append("Catalog: \(snapshot.apps.count) apps, installed \(installed.count), updates \(pendingUpdates.count)")
        if let lastCheck = preferences.lastUpdateCheck {
            lines.append("Last update check: \(Self.dayAndTime(lastCheck))\(lastUpdateCheckFailure.map { ", failed: \($0)" } ?? "")")
        }

        // The last crashes of the past two weeks: how it ended and where.
        let crashes = CrashReports.recent(since: now.addingTimeInterval(-14 * 86_400)).prefix(2)
        if !crashes.isEmpty {
            lines.append("")
            lines.append("Recent crashes:")
            for crash in crashes {
                lines.append("  \(Self.dayAndTime(crash.date)) \(crash.process) \(crash.version ?? "?"): \(crash.summary)")
                lines += crash.frames.prefix(6).map { "    \($0)" }
            }
        }

        let failures = operations
            .filter { if case .failed = $0.state { return true } else { return false } }
            .suffix(5)
        if !failures.isEmpty {
            lines.append("")
            lines.append("Recent failures:")
            for operation in failures {
                guard case .failed(let message) = operation.state else { continue }
                let when = operation.finishedAt.map(Self.dayAndTime) ?? "?"
                lines.append("  \(when) \(operation.kind.rawValue) \(operation.title): \(Self.homeRelative(message))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Once per launch: when Hoppery (or its background updater) crashed since the last launch, says so in the
    /// banner, plainly, with where the details are. Nothing is sent anywhere; the report stays on the Mac.
    /// - Parameter defaults: where the time of the last look is kept (tests pass their own).
    public func noteCrashSinceLastLaunch(defaults: UserDefaults = .standard, now: Date = .now,
                                         reports: URL = CrashReports.folder) {
        let key = "Hoppery.lastCrashCheck"
        let since = defaults.object(forKey: key) as? Date ?? now
        defaults.set(now, forKey: key)
        guard let crash = CrashReports.recent(in: reports, since: since).first else { return }
        let message = if crash.process == "HopperyAgent" {
            String(localized: "Hoppery’s background updater quit unexpectedly last time. To copy the details, choose Help → Copy Support Information.",
                   bundle: #bundle)
        } else {
            String(localized: "Hoppery quit unexpectedly last time. To copy the details, choose Help → Copy Support Information.",
                   bundle: #bundle)
        }
        showBanner(message, kind: .info)
    }

    static func homeRelative(_ text: String) -> String {
        let home = ShellEnvironment.homeDirectory.path
        return text.replacingOccurrences(of: home, with: "~")
    }

    private static func dayAndTime(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.colon))
    }
}
