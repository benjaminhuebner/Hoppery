//
//  UpdatesPackageManagers.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Rows above the updates for a shown package manager that isn't installed, is being installed, or failed to
/// install. A manager's own update isn't listed here: it is on the Homebrew page and in Settings → Sources.
struct PackageManagerRows: View {
    let kinds: [SourceKind]

    /// The managers that are missing or being installed, Homebrew first.
    static func kinds(model: HopperyModel) -> [SourceKind] {
        model.shownSources
            .filter { model.managerStatus[$0.kind]?.isInstalled == true || $0.isEnabled }
            .map(\.kind)
            .filter { isMissing($0, model: model) }
    }

    private static func isMissing(_ kind: SourceKind, model: HopperyModel) -> Bool {
        let status = model.managerStatus[kind] ?? .unknown
        if status != .unknown, !status.isInstalled { return true }
        // Being installed, or its install just failed: the row stays until that is settled.
        guard let install = model.latestManagerInstall(for: kind) else { return false }
        return !install.isFinished || install.failureMessage != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(kinds, id: \.self) { kind in
                ManagerRow(kind: kind, showsSeparator: kind != kinds.last)
            }
        }
    }
}

private struct ManagerRow: View {
    let kind: SourceKind
    let showsSeparator: Bool

    @EnvironmentModel private var model

    var body: some View {
        let status = model.managerStatus[kind] ?? .unknown
        let install = model.latestManagerInstall(for: kind)
        let active = install.flatMap { $0.isFinished ? nil : $0 }

        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: UpdateRowMetrics.iconSpacing) {
                SourceIcon(kind: kind, size: UpdateRowMetrics.iconSize)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.displayName)
                        .rowTitle()
                    if active == nil, let failure = install?.failureMessage {
                        FailureLine(message: failureLine(.bootstrap, failure), lineLimit: 1)
                    } else {
                        detail(status: status, active: active)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: Theme.Spacing.m)
                trailing(status: status, active: active)
            }
            .padding(.vertical, UpdateRowMetrics.rowPadding)
            if showsSeparator {
                Divider()
                    .padding(.leading, UpdateRowMetrics.separatorInset)
            }
        }
        .brewAnimation(Theme.Motion.smooth, value: active?.id)
    }

    /// The status while it is being installed, or why it's needed.
    @ViewBuilder
    private func detail(status: BackendStatus, active: BrewOperation?) -> some View {
        if let active {
            Text(active.state == .queued
                 ? String(localized: "Waiting", bundle: #bundle)
                 : (active.reportedPhase ?? active.kind.verb))
                .secondaryText()
                .lineLimit(1)
        } else if status == .unknown {
            Text("Checking…", bundle: #bundle).secondaryText()
        } else if !status.isInstalled {
            Text(kind == .homebrew ? "Not installed. Hoppery needs it to install apps."
                 : "Not installed. Used for \(model.preferences.noun(for: .formula).plural).", bundle: #bundle)
                .secondaryText()
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func trailing(status: BackendStatus, active: BrewOperation?) -> some View {
        if let active {
            Button {
                model.cancel(active)
            } label: {
                LiquidPill(level: active.state == .queued ? 0 : max(active.progress ?? 0, 0.1), isFlowing: active.isRunning)
            }
            .buttonStyle(.plain)
            .animation(Theme.Motion.liquid, value: active.progress)
            .help(localized("Cancel"))
            .accessibilityLabel(cancelLabel(active))
            .accessibilityValue(active.progress.map(Formatters.percent)
                                ?? String(localized: "In progress", bundle: #bundle))
        } else if status == .unknown || status.isInstalled {
            Color.clear.frame(width: PillSize.small.minWidth, height: PillSize.small.height)
        } else {
            Button(localized("Install")) { model.installManager(kind) }
                .pillButton(.primary)
                .help(localized("Install \(kind.displayName). Hoppery may ask for your password."))
                .accessibilityLabel(localized("Install \(kind.displayName)"))
        }
    }

    private func cancelLabel(_ operation: BrewOperation) -> LocalizedStringResource {
        switch operation.kind {
        case .install, .bootstrap: localized("Cancel installing \(kind.displayName)")
        case .update, .maintenance: localized("Cancel updating \(kind.displayName)")
        case .uninstall: localized("Cancel removing \(kind.displayName)")
        }
    }
}
