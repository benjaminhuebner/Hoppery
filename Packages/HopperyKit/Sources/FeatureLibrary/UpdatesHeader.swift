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
            PageHeader(title: "Updates", subtitle: Self.statusLine(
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
                    Text("Check for Updates").hidden()
                    Text(checking ? "Checking…" : "Check for Updates")
                        .contentTransition(.opacity)
                }
            }
        }
        .pillButton(.neutral, size: .large)
        .fixedSize()
        .disabled(checking)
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
        .help(done < total ? "Updating \(LibraryFormat.count(total, "app", "apps"))" : "Updates finished")
        .accessibilityLabel("Updating all apps")
        .accessibilityValue(Formatters.progressCount(done, of: total))
    }
}
