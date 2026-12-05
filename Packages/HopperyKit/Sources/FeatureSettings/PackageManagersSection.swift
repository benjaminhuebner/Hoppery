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
        if case .xcodeLicense? = status.blocker {
            return String(localized: "Waiting for the Xcode license agreement", bundle: #bundle)
        }
        let available = model.managerUpdates[kind].map {
            String(localized: "\(Formatters.version($0)) available", bundle: #bundle)
        }
        switch style {
        case .actionable:
            return available
        case .path:
            return nil
        case .version:
            var parts: [String] = [
                status.version.map { String(localized: "Version \(Formatters.version($0))", bundle: #bundle) }
                    ?? String(localized: "Installed", bundle: #bundle)
            ]
            if let available {
                parts.append(available)
            } else if let updated = model.lastManagerUpdate(kind) {
                parts.append(String(localized: "Updated \(Formatters.relativeDateInSentence(updated))", bundle: #bundle))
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
                    .accessibilityLabel(localized("Checking \(kind.displayName)"))
            } else if status.isInstalled {
                if offersUpdate, let version = model.managerUpdates[kind] {
                    Button(localized("Update")) { model.updateManager(kind) }
                        .help(updateHelp(to: version))
                        .accessibilityLabel(localized("Update \(kind.displayName) to \(Formatters.version(version))"))
                }
            } else {
                Button(localized("Install")) { model.installManager(kind) }
                    .help(localized("Install \(kind.displayName) on this Mac"))
                    .accessibilityLabel(localized("Install \(kind.displayName)"))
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
        case (.homebrew, true): return String(localized: "Installs \(target) with brew update", bundle: #bundle)
        case (_, true): return String(localized: "Installs \(target), then runs zb update", bundle: #bundle)
        default: return String(localized: "Installs \(target)", bundle: #bundle)
        }
    }
}

/// Show in Finder and Copy Path for a manager's executable (the Homebrew page's context menus).
struct ManagerPathMenuItems: View {
    let kind: SourceKind

    @EnvironmentModel private var model

    var body: some View {
        if let path = model.managerStatus[kind]?.executablePath {
            Button(localized("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            Button(localized("Copy Path")) { Clipboard.copy(path) }
        }
    }
}
