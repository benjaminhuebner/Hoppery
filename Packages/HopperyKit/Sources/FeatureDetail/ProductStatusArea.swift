//
//  ProductStatusArea.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The status line under the product page's action row. It has a fixed height, so starting, finishing or failing an
/// operation never moves the page:
///
/// - working: the phase ("Downloading…", "Waiting…"); the percent is in the pill, whose liquid shows the level.
/// - failed (within the last hour): what failed ("Couldn’t install": the page's title already names the app),
///   "Try Again", "Details" and, always last, a small × to dismiss it.
/// - idle: "Installed outside Hoppery", "Needs macOS 27 or later.", or which package manager is missing.
///
/// After a failure, "Details" shows the message and the log below the line. In expert mode the console at the bottom
/// of the window has every command and its output, so there's no second copy here.
struct ProductStatusArea: View {
    let app: CatalogApp
    /// Retrying a failed removal needs the uninstall options again, so it reopens the sheet.
    let onRequestUninstall: () -> Void

    @EnvironmentModel private var model
    @State private var dismissedFailure: BrewOperation.ID?
    @State private var showsOutput = false

    private static let lineHeight: CGFloat = 18
    /// How long a failure stays on the page.
    private static let failureWindow: TimeInterval = 60 * 60

    var body: some View {
        let active = model.activeOperation(for: app.id)
        let failure = active == nil ? recentFailure : nil
        let expertMode = model.preferences.expertMode
        let output = showsOutput && !expertMode ? (failure ?? lastOperation) : nil
        let offersOutput = !expertMode && (failure != nil || output != nil)

        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.m) {
                if let active {
                    ActiveOperationStatus(operation: active)
                } else if let failure {
                    FailedOperationStatus(
                        title: failureTitle(failure),
                        message: failure.failureMessage,
                        retryTitle: failure.kind == .uninstall ? "Try Again…" : "Try Again",
                        onRetry: { retry(failure) }
                    )
                } else {
                    IdleStatus(app: app)
                }
                if offersOutput {
                    OutputToggle(title: "Details", isExpanded: $showsOutput)
                }
                // The × closes the whole line, so it comes last, after every action on it.
                if let failure {
                    DismissFailureButton {
                        withBrewAnimation(Theme.Motion.fade) {
                            dismissedFailure = failure.id
                            showsOutput = false
                        }
                    }
                }
            }
            .frame(height: Self.lineHeight, alignment: .leading)
            .transition(.opacity)

            if let output, offersOutput {
                OperationOutput(operation: output, failureMessage: output.id == failure?.id ? failure?.failureMessage : nil)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .brewAnimation(Theme.Motion.fade, value: active?.id)
        .brewAnimation(Theme.Motion.fade, value: failure?.id)
    }

    /// The latest operation for this app, if it failed within the last hour and wasn't dismissed.
    private var recentFailure: BrewOperation? {
        guard let latest = model.operations.last(where: { $0.appID == app.id && $0.isFinished }),
              latest.failureMessage != nil, latest.id != dismissedFailure,
              let finishedAt = latest.finishedAt,
              Date.now.timeIntervalSince(finishedAt) < Self.failureWindow else { return nil }
        return latest
    }

    /// The most recent operation for this app, so an open console doesn't vanish the moment its work finishes.
    private var lastOperation: BrewOperation? {
        model.operations.last { $0.appID == app.id }
    }

    private func failureTitle(_ operation: BrewOperation) -> String {
        switch operation.kind {
        case .install: "Couldn’t install"
        case .update: "Couldn’t update"
        case .uninstall: "Couldn’t uninstall"
        case .maintenance, .bootstrap: "Couldn’t finish"
        }
    }

    /// Starts the same work again. Shows a banner when it can't be started, so the click never goes unanswered.
    private func retry(_ operation: BrewOperation) {
        let started: Bool
        switch operation.kind {
        case .install:
            if model.installState(for: app.id) == .installedExternally, operation.sourceID == .homebrew {
                started = model.adopt(app.id) != nil
            } else {
                let offer = operation.sourceID.flatMap { id in app.offers.first { $0.sourceID == id } }
                started = model.install(app.id, using: offer) != nil
            }
        case .update:
            started = model.update(app.id) != nil
        case .uninstall:
            onRequestUninstall()
            return
        case .maintenance, .bootstrap:
            return
        }
        // A start that waits for the answer about a blocked manager (the sheet is up) hasn't failed.
        if !started, model.bannerMessage == nil, model.blockerRequest == nil {
            model.showBanner("\(operation.title) couldn’t start again. Its source may not be available right now.",
                             kind: .problem)
        }
    }
}

// MARK: - Line contents

/// "Downloading…". Observes only this operation's phase; the percent is in the pill.
private struct ActiveOperationStatus: View {
    let operation: BrewOperation

    var body: some View {
        Text(phaseText)
            .contentTransition(.opacity)
            .font(Theme.Typography.secondary)
            .foregroundStyle(.brewTextSecondary)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
    }

    private var phaseText: String {
        if operation.state == .queued { return "Waiting…" }
        // The phase ("Downloading", "Verifying") says more than the verb; fall back to the verb before one arrives.
        return (operation.reportedPhase ?? operation.kind.verb) + "…"
    }
}

/// "▲ Couldn’t install  Try Again" on the status line; "Details" and the × follow it there (`ProductStatusArea`).
/// The triangle has the warning color every failure symbol has.
private struct FailedOperationStatus: View {
    let title: String
    let message: String?
    let retryTitle: String
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(Theme.Typography.caption)
                .foregroundStyle(.brewWarning)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Typography.secondary)
                .foregroundStyle(.brewTextPrimary)
                .lineLimit(1)
                .help(message ?? title)
            Button(retryTitle, action: onRetry)
                .buttonStyle(.brewText)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The small × that closes the failure line.
private struct DismissFailureButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(Theme.Typography.caption.weight(.semibold))
                .foregroundStyle(.brewTextSecondary)
                .frame(width: 16, height: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help("Dismiss")
        .accessibilityLabel("Dismiss")
    }
}

/// Status while nothing runs: only what explains the pill (outside Hoppery, a macOS this Mac doesn't have, a missing
/// package manager).
private struct IdleStatus: View {
    let app: CatalogApp

    @EnvironmentModel private var model

    var body: some View {
        if let text {
            Text(text)
                .secondaryText()
                .lineLimit(1)
                .transition(.opacity)
        }
    }

    private var text: String? {
        switch model.installState(for: app.id) {
        case .installedExternally:
            return "Installed outside Hoppery"
        case .notInstalled:
            if let needed = MacOSRequirement.unmetVersion(for: app.minimumSystemVersion) {
                return "Needs macOS \(needed) or later."
            }
            guard let missing = model.missingManager(for: app) else { return nil }
            // Still detecting the package managers (launch): Get stays disabled, but don't claim one is missing.
            if model.managerStatus[missing] == .unknown { return nil }
            return ProductSourcesText.requires(missing.displayName, expertMode: model.preferences.expertMode)
        case .installed, .updateAvailable, .queued, .working:
            return nil
        }
    }
}

private struct OutputToggle: View {
    let title: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withBrewAnimation(Theme.Motion.smooth) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                DisclosureChevron(isExpanded: isExpanded)
            }
        }
        .buttonStyle(.brewText(.secondary))
        .accessibilityLabel(isExpanded ? "Hide \(title.lowercased())" : "Show \(title.lowercased())")
    }
}

/// The failure message (when there is one) and the operation's log.
private struct OperationOutput: View {
    let operation: BrewOperation
    let failureMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if let failureMessage {
                Text(failureMessage)
                    .secondaryText()
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ConsoleView(operation: operation)
                .frame(height: 200)
        }
    }
}

#Preview("Status, installing (expert)") {
    let model = HopperyModel.preview(expertMode: true)
    model.previewStartInstall(.cask("raycast"))
    return BrewPreviewPair(alignment: .topLeading) {
        ProductStatusArea(app: SampleData.app("raycast"), onRequestUninstall: {})
    }
    .frame(width: 900, height: 120)
    .environment(model)
}
