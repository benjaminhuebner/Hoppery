//
//  ActivityLogView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The Activity Log window: this session's installs, updates and removals, grouped by day, with the selected
/// operation's state and output beside the list. Expects the model in the environment.
public struct ActivityLogView: View {
    @EnvironmentModel private var model

    /// nil follows `defaultSelection`.
    @State private var selection: UUID?
    @State private var uninstallRequest: UninstallRequest?

    public init() {}

    public var body: some View {
        let running = model.runningOperationsInOrder
        let finished = model.finishedOperations()
        let all = running + finished
        let shown = selection.flatMap { id in all.first { $0.id == id } } ?? Self.defaultSelection(running: running, finished: finished)

        Group {
            if all.isEmpty {
                EmptyStateView(
                    String(localized: "No Activity Yet", bundle: #bundle),
                    systemImage: "clock",
                    message: String(localized: "Installs, updates and removals appear here while Hoppery is open.",
                                    bundle: #bundle)
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.brewCanvas)
            } else {
                NavigationSplitView {
                    ActivityList(
                        groups: ActivityGroup.make(running: running, finished: finished),
                        selection: Binding(get: { shown?.id }, set: { selection = $0 }),
                        uninstallAgain: { id in uninstallRequest = UninstallRequest(appIDs: [id]) }
                    )
                    .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
                } detail: {
                    if let shown {
                        ActivityDetail(operation: shown) { id in uninstallRequest = UninstallRequest(appIDs: [id]) }
                            .id(shown.id)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(localized("Clear Finished")) {
                            withBrewAnimation(Theme.Motion.smooth) {
                                model.clearFinishedOperations()
                            }
                        }
                        .disabled(finished.isEmpty)
                    }
                }
            }
        }
        .sheet(item: $uninstallRequest) { request in
            UninstallConfirmation(appIDs: request.appIDs)
        }
    }

    private static func defaultSelection(running: [BrewOperation], finished: [BrewOperation]) -> BrewOperation? {
        running.first ?? finished.first { $0.failureMessage != nil } ?? finished.first
    }
}

// MARK: - Groups

private struct ActivityGroup: Identifiable {
    let title: String
    let operations: [BrewOperation]
    var id: String { title }

    static func make(running: [BrewOperation], finished: [BrewOperation]) -> [ActivityGroup] {
        let calendar = Calendar.current
        let now = Date.now
        var today: [BrewOperation] = [], yesterday: [BrewOperation] = [], earlier: [BrewOperation] = []
        for operation in finished {
            let date = operation.startedAt ?? operation.createdAt
            if calendar.isDate(date, inSameDayAs: now) {
                today.append(operation)
            } else if let previous = calendar.date(byAdding: .day, value: -1, to: now),
                      calendar.isDate(date, inSameDayAs: previous) {
                yesterday.append(operation)
            } else {
                earlier.append(operation)
            }
        }
        return [
            ActivityGroup(title: String(localized: "In Progress", bundle: #bundle), operations: running),
            ActivityGroup(title: String(localized: "Today", bundle: #bundle), operations: today),
            ActivityGroup(title: String(localized: "Yesterday", bundle: #bundle), operations: yesterday),
            ActivityGroup(title: String(localized: "Earlier", bundle: #bundle), operations: earlier),
        ].filter { !$0.operations.isEmpty }
    }
}

// MARK: - List

private struct ActivityList: View {
    let groups: [ActivityGroup]
    @Binding var selection: UUID?
    let uninstallAgain: (AppID) -> Void

    @EnvironmentModel private var model

    var body: some View {
        List(selection: $selection) {
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.operations) { operation in
                        ActivityRow(operation: operation)
                            .tag(operation.id)
                            .contextMenu {
                                Button(localized("Copy Log")) { Clipboard.copy(operation.transcript) }
                                    .disabled(operation.log.isEmpty)
                                if operation.isFinished, OperationRetry.canRetry(operation) {
                                    RetryButton(operation: operation, model: model, uninstallAgain: uninstallAgain)
                                }
                                if !operation.isFinished {
                                    Divider()
                                    Button(localized("Cancel")) { model.cancel(operation) }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct ActivityRow: View {
    let operation: BrewOperation

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ActivityIcon(operation: operation, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(operation.title)
                    .font(Theme.Typography.rowTitle)
                    .lineLimit(1)
                ActivityStatus(operation: operation, includesDate: false)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

private struct ActivityStatus: View {
    let operation: BrewOperation
    let includesDate: Bool

    var body: some View {
        switch operation.state {
        case .queued:
            Text("Waiting", bundle: #bundle)
        case .running:
            let phase = operation.reportedPhase ?? operation.kind.verb
            if let progress = operation.progress {
                Text(verbatim: "\(phase) · \(Formatters.percent(progress))")
                    .monospacedDigit()
                    .contentTransition(.numericText(value: progress))
            } else {
                Text(phase)
            }
        case .succeeded:
            Text(verbatim: "\(operation.kind.finishedWord) · \(time)")
        case .cancelled:
            let cancelled = String(localized: "Cancelled", bundle: #bundle)
            Text(verbatim: includesDate ? "\(cancelled) · \(time)" : cancelled)
        case .failed:
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.brewWarning)
                    .accessibilityLabel(localized("Failed"))
                Text(verbatim: includesDate ? "\(operation.kind.failedWord) · \(time)" : operation.kind.failedWord)
            }
        }
    }

    /// The list shows only the time (its group names the day); the detail adds the day, and the year only when it
    /// isn't this year.
    private var time: String {
        let date = operation.finishedAt ?? operation.startedAt ?? operation.createdAt
        let clock = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Formatters.locale))
        guard includesDate else { return clock }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today at \(clock)", bundle: #bundle) }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday at \(clock)", bundle: #bundle) }
        guard calendar.isDate(date, equalTo: .now, toGranularity: .year) else { return Formatters.dateTime(date) }
        let day = date.formatted(Date.FormatStyle(locale: Formatters.locale).month(.abbreviated).day())
        return String(localized: "\(day) at \(clock)", bundle: #bundle)
    }
}

// MARK: - Detail

private struct ActivityDetail: View {
    let operation: BrewOperation
    let uninstallAgain: (AppID) -> Void

    @EnvironmentModel private var model
    @State private var showsOutput = false

    var body: some View {
        let expert = model.preferences.expertMode
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(alignment: .center, spacing: Theme.Spacing.m) {
                ActivityIcon(operation: operation, size: 48)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(operation.title)
                        .panelTitle()
                        .lineLimit(1)
                    ActivityStatus(operation: operation, includesDate: true)
                        .secondaryText()
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Spacing.m)
                if !operation.isFinished {
                    Button(localized("Cancel")) { model.cancel(operation) }
                        .pillButton(.neutral)
                } else if OperationRetry.canRetry(operation) {
                    RetryButton(operation: operation, model: model, uninstallAgain: uninstallAgain)
                        .pillButton(.neutral)
                }
            }

            if !operation.isFinished {
                LiquidProgressBar(value: operation.state == .queued ? 0 : operation.progress)
                    .transition(.opacity)
            }

            if let message = operation.failureMessage {
                // No `fixedSize`: the split view measures the detail at a sliver's width, where a fixed-height text
                // grows hundreds of points tall and pushes both columns out of the window.
                Text(message)
                    .bodyText()
                    .textSelection(.enabled)
                    .frame(maxWidth: Theme.textWidth, alignment: .leading)
            }

            if expert {
                ConsoleView(operation: operation)
                    .frame(minHeight: 200, maxHeight: .infinity)
            } else {
                Button {
                    withBrewAnimation(Theme.Motion.smooth) { showsOutput.toggle() }
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(showsOutput ? "Hide Output" : "Show Output", bundle: #bundle)
                        DisclosureChevron(isExpanded: showsOutput)
                    }
                }
                .buttonStyle(.brewText(.secondary))
                .accessibilityLabel(showsOutput ? localized("Hide output of \(operation.title)")
                                                : localized("Show output of \(operation.title)"))
                if showsOutput {
                    ConsoleView(operation: operation)
                        .frame(minHeight: 200, maxHeight: .infinity)
                        .transition(.opacity)
                }
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.brewCanvas)
        .brewAnimation(Theme.Motion.smooth, value: operation.isFinished)
    }
}

/// The app's icon, or the package manager's logo for a source operation.
private struct ActivityIcon: View {
    let operation: BrewOperation
    let size: CGFloat

    @EnvironmentModel private var model

    var body: some View {
        if let id = operation.appID, let app = model.app(id) {
            AppIconView(app: app, size: size)
        } else if let id = operation.appID {
            AppIconView(request: ArtworkRequest(appID: id, name: operation.title), isCommandLine: id.kind == .formula,
                        size: size)
        } else {
            SourceIcon(kind: operation.sourceID.map { model.sourceKind(of: $0) } ?? .homebrew, size: size)
        }
    }
}

private extension OperationKind {
    var finishedWord: String {
        switch self {
        case .install, .bootstrap:
            String(localized: "Installed (outcome)", defaultValue: "Installed", bundle: #bundle,
                   comment: "What happened to one app or tool; not the Installed page.")
        case .update, .maintenance: String(localized: "Updated", bundle: #bundle)
        case .uninstall: String(localized: "Removed", bundle: #bundle)
        }
    }

    var failedWord: String {
        switch self {
        case .install, .bootstrap: String(localized: "Couldn’t install", bundle: #bundle)
        case .update, .maintenance: String(localized: "Couldn’t update", bundle: #bundle)
        case .uninstall: String(localized: "Couldn’t uninstall", bundle: #bundle)
        }
    }
}

// MARK: - Previews

#Preview("Activity log") {
    let model = HopperyModel.preview(expertMode: true)
    model.previewStartInstall(.cask("ghostty"))
    model.previewStartInstall(.cask("orbstack"))
    model.updateManagers()
    return ActivityLogView()
        .environment(model)
        .frame(width: 720, height: 600)
}

#Preview("Activity log, empty") {
    ActivityLogView()
        .environment(HopperyModel.preview())
        .frame(width: 640, height: 420)
}
