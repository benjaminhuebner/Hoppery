//
//  UpdatesHeader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

// The Updates page's header: the title, the status line under it, Check for Updates and Update All.

struct UpdatesHeader: View {
    let showsUpdateAll: Bool
    /// Pending updates that aren't running yet.
    let updatable: [AppID]
    @Binding var batch: [BrewOperation]

    @EnvironmentModel private var model

    var body: some View {
        LiveDate { now in
            PageHeader(title: String(localized: "Updates", bundle: #bundle), subtitle: Self.statusLine(
                automaticUpdates: model.preferences.autoUpdateApps,
                lastChecked: model.preferences.lastUpdateCheck,
                now: now
            )) {
                CheckForUpdatesButton()
                if showsUpdateAll {
                    UpdateAllControl(updatable: updatable, batch: $batch)
                        .transition(.opacity)
                }
            }
        }
        .brewAnimation(Theme.Motion.fade, value: showsUpdateAll)
    }

    /// "Automatic updates are on · Last checked 5 min ago". It keeps the last date while a check runs: the button says
    /// "Checking…".
    private static func statusLine(automaticUpdates: Bool, lastChecked: Date?, now: Date) -> String {
        let automatic = automaticUpdates
            ? String(localized: "Automatic updates are on", bundle: #bundle)
            : String(localized: "Automatic updates are off", bundle: #bundle)
        return "\(automatic) · \(Formatters.lastChecked(lastChecked, now: now))"
    }
}

private struct CheckForUpdatesButton: View {
    @EnvironmentModel private var model

    var body: some View {
        let checking = model.isCheckingForUpdates
        Button {
            Task { await model.checkForUpdates() }
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
                // As wide as "Check for Updates" either way, so the pill doesn't shift while it checks.
                ZStack {
                    Text("Check for Updates", bundle: #bundle).hidden()
                    Text(checking ? "Checking…" : "Check for Updates", bundle: #bundle)
                        .contentTransition(.opacity)
                }
            }
        }
        .pillButton(.neutral, size: .large)
        .fixedSize()
        .disabled(checking)
    }
}

/// "Update All", which becomes a progress pill ("2 of 6") while the run lasts. It also follows runs started elsewhere
/// (menu bar, ⌘⇧U) once nothing is left to start.
private struct UpdateAllControl: View {
    /// Pending updates that aren't running yet.
    let updatable: [AppID]
    /// The run's operations; owned by the page so the finished glass can stay after the list empties.
    @Binding var batch: [BrewOperation]

    @EnvironmentModel private var model

    private static let width: CGFloat = 136

    private static func updateAllHelp(count: Int) -> String {
        switch count {
        case 0: String(localized: "All updates are in progress", bundle: #bundle)
        case 1: String(localized: "Install the update", bundle: #bundle)
        default: String(localized: "Install all \(count) updates", bundle: #bundle)
        }
    }

    var body: some View {
        let activeUpdates = model.activeOperations.filter { $0.kind == .update }
        let isComplete = !batch.isEmpty && batch.allSatisfy(\.isFinished)

        PillWidth(minWidth: Self.width) {
            // Hidden, it gives the width: a longer translation of "Update All" widens the pill and its progress pill.
            Button {} label: { Text("Update All", bundle: #bundle) }
                .pillButton(.primary, size: .large)
                .hidden()
            if batch.isEmpty {
                Button {
                    start()
                } label: {
                    Text("Update All", bundle: #bundle)
                        .frame(maxWidth: .infinity)
                }
                .pillButton(.primary, size: .large)
                .disabled(updatable.isEmpty)
                .help(Self.updateAllHelp(count: updatable.count))
                .transition(.opacity)
            } else {
                BatchPill(operations: batch)
                    .contextMenu {
                        Button(localized("Stop Remaining Updates")) {
                            for operation in batch where !operation.isFinished { model.cancel(operation) }
                        }
                        .disabled(isComplete)
                    }
                    .transition(.opacity)
            }
        }
        .brewAnimation(Theme.Motion.smooth, value: batch.isEmpty)
        .onChange(of: activeUpdates.map(\.id), initial: true) { _, _ in
            // A run started elsewhere: show its progress once there's nothing left for Update All to start.
            if batch.isEmpty, updatable.isEmpty, !activeUpdates.isEmpty {
                batch = activeUpdates
            }
        }
        .task(id: isComplete) {
            guard isComplete else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withBrewAnimation(Theme.Motion.smooth) { batch = [] }
        }
    }

    private func start() {
        let operations = updatable.compactMap { model.update($0) }
        guard !operations.isEmpty else { return }
        withBrewAnimation(Theme.Motion.smooth) { batch = operations }
    }
}

/// As wide as its first subview at its natural width, and at least `minWidth`; every subview gets that width.
private struct PillWidth: Layout {
    var minWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let template = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: max(minWidth, template.width), height: template.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

/// The liquid level is the finished share; running updates add their own progress, so it rises smoothly.
private struct BatchPill: View {
    let operations: [BrewOperation]

    var body: some View {
        let total = operations.count
        let done = operations.count(where: \.isFinished)
        let running = operations.reduce(0.0) { sum, operation in
            operation.isRunning ? sum + (operation.progress ?? 0) : sum
        }
        let level = total == 0 ? 0 : min(1, (Double(done) + running) / Double(total))

        LiquidPill(level: level, axis: .horizontal, isFlowing: done < total, size: .large) {
            Text(Formatters.progressCount(done, of: total))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(done)))
                .frame(maxWidth: .infinity)
        }
        .brewAnimation(Theme.Motion.liquid, value: level)
        .brewAnimation(Theme.Motion.snappy, value: done)
        .help(done < total ? localized("Updating \(total) apps") : localized("Updates finished"))
        .accessibilityLabel(localized("Updating all apps"))
        .accessibilityValue(Formatters.progressCount(done, of: total))
    }
}
