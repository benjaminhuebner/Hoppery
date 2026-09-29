//
//  PackageManagersSection.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.09.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

// A package manager's state inside its row, in Settings → Sources and on the Homebrew page.

/// The status lines under a manager's name; every style adds the last failure.
struct ManagerStatusLines: View {
    enum Style {
        /// Settings → Sources: only something to act on, such as a newer version or a block.
        case actionable
        /// The executable's path.
        case path
        /// "Version 0.4.2 · Updated 2 days ago", or the version that is available.
        case version
    }

    let kind: SourceKind
    var style: Style = .actionable

    @EnvironmentModel private var model

    var body: some View {
        let status = model.managerStatus[kind] ?? .unknown
        if status.isInstalled {
            if let line = line(for: status) {
                Text(line)
                    .modifier(DetailStyle(style: style))
                    .lineLimit(1)
            }
            if style == .path, let path = status.executablePath {
                CodeText(Formatters.abbreviatedPath(path))
            }
        }
        if let failure = lastFailure(status) {
            Text(failure)
                .modifier(DetailStyle(style: style))
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    /// `.actionable` lines sit in a Settings form; the others on the Homebrew page.
    private struct DetailStyle: ViewModifier {
        let style: Style

        func body(content: Content) -> some View {
            if style == .actionable {
                content.captionText()
            } else {
                content.secondaryText()
            }
        }
    }

    private func line(for status: BackendStatus) -> String? {
        // Installed, but it can't run: that matters more than the version.
        if case .xcodeLicense? = status.blocker { return "Waiting for the Xcode license agreement" }
        let available = model.managerUpdates[kind].map { "\(Formatters.version($0)) available" }
        switch style {
        case .actionable:
            return available
        case .path:
            return nil
        case .version:
            var parts: [String] = [status.version.map { "Version \(Formatters.version($0))" } ?? "Installed"]
            if let available {
                parts.append(available)
            } else if let updated = model.lastManagerUpdate(kind) {
                parts.append("Updated \(Formatters.relativeDateInSentence(updated))")
            }
            return parts.joined(separator: " · ")
        }
    }

    /// The last install (while still missing) or update that failed. The engine's message already starts with
    /// "Couldn’t …", so nothing is put in front of it.
    private func lastFailure(_ status: BackendStatus) -> String? {
        if !status.isInstalled, let message = model.latestManagerOperation(.bootstrap, for: kind)?.failureMessage {
            return message
        }
        if let message = model.latestManagerOperation(.maintenance, for: kind)?.failureMessage {
            return message
        }
        return nil
    }
}

/// Install when the manager is missing, Update when a newer version is out (unless `offersUpdate` is false), or the
/// running install or update.
struct ManagerActionButton: View {
    let kind: SourceKind
    var offersUpdate = true

    @EnvironmentModel private var model

    var body: some View {
        let status = model.managerStatus[kind] ?? .unknown
        Group {
            if let operation = activeOperation {
                InlineOperationProgress(operation: operation)
                    .transition(.opacity)
            } else if status == .unknown {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Checking \(kind.displayName)")
            } else if status.isInstalled {
                if offersUpdate, let version = model.managerUpdates[kind] {
                    Button("Update") { model.updateManager(kind) }
                        .help(updateHelp(to: version))
                        .accessibilityLabel("Update \(kind.displayName) to \(Formatters.version(version))")
                }
            } else {
                Button("Install") { model.installManager(kind) }
                    .help("Install \(kind.displayName) on this Mac")
                    .accessibilityLabel("Install \(kind.displayName)")
            }
        }
        .brewAnimation(Theme.Motion.smooth, value: activeOperation?.id)
    }

    private var activeOperation: BrewOperation? {
        model.activeManagerOperation(.bootstrap, for: kind) ?? model.activeManagerOperation(.maintenance, for: kind)
    }

    private func updateHelp(to version: String) -> String {
        let target = "\(kind.displayName) \(Formatters.version(version))"
        switch (kind, model.preferences.expertMode) {
        case (.homebrew, true): return "Installs \(target) with brew update"
        case (_, true): return "Installs \(target), then runs zb update"
        default: return "Installs \(target)"
        }
    }
}

/// Show in Finder and Copy Path for a manager's executable (the Homebrew page's context menus).
struct ManagerPathMenuItems: View {
    let kind: SourceKind

    @EnvironmentModel private var model

    var body: some View {
        if let path = model.managerStatus[kind]?.executablePath {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            Button("Copy Path") { Clipboard.copy(path) }
        }
    }
}
