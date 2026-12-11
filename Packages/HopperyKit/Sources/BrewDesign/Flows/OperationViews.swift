//
//  OperationViews.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import AppKit
import BrewCore
import SwiftUI

// MARK: - Standard progress

/// One operation in standard mode: its icon, name, phase and percent, a `LiquidProgressBar` and a cancel button while
/// it runs; the outcome ("Installed 5 min ago", the error, "Cancelled") once it's done. Rows stand
/// `Theme.Spacing.rowGap` apart.
public struct OperationProgressView: View {
    private let operation: BrewOperation
    private let onSelect: (() -> Void)?

    @EnvironmentModel private var model

    /// - Parameter onSelect: makes the row's icon and text a button that calls this; the cancel button stays separate.
    public init(operation: BrewOperation, onSelect: (() -> Void)? = nil) {
        self.operation = operation
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            if let onSelect {
                Button(action: onSelect) {
                    summary.contentShape(.rect)
                }
                .buttonStyle(.plain)
            } else {
                summary
            }

            if !operation.isFinished {
                Button {
                    model.cancel(operation)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.brewTextSecondary)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(localized("Cancel"))
                .accessibilityLabel(cancelLabel)
                .transition(.opacity)
            }
        }
        .brewAnimation(Theme.Motion.smooth, value: operation.isFinished)
    }

    private var cancelLabel: LocalizedStringResource {
        let title = operation.title
        return switch operation.kind {
        case .install, .bootstrap: localized("Cancel installing \(title)")
        case .update, .maintenance: localized("Cancel updating \(title)")
        case .uninstall: localized("Cancel removing \(title)")
        }
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            OperationIcon(operation: operation, size: Theme.IconSize.row)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                    Text(operation.title)
                        .rowTitle()
                        .lineLimit(1)
                    Spacer(minLength: Theme.Spacing.s)
                    if operation.isRunning, let progress = operation.progress {
                        Text(Formatters.percent(progress))
                            .font(Theme.Typography.secondary)
                            .monospacedDigit()
                            .foregroundStyle(.brewTextSecondary)
                            .contentTransition(.numericText(value: progress))
                    }
                }
                if !operation.isFinished {
                    LiquidProgressBar(value: operation.state == .queued ? 0 : operation.progress)
                        .transition(.opacity)
                }
                StatusLine(operation: operation)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Phase while running; outcome when finished. Only finished rows tick (every 30 s) to keep "5 min ago" true.
private struct StatusLine: View {
    let operation: BrewOperation

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            switch operation.state {
            case .succeeded:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.brewTextSecondary)
                    .accessibilityHidden(true)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(succeededText(now: context.date))
                }
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.brewDanger)
                    .accessibilityLabel(localized("Failed"))
                Text(message)
                    .textSelection(.enabled)
            case .cancelled:
                Text("Cancelled", bundle: #bundle)
            case .queued:
                Text("Waiting", bundle: #bundle)
            case .running:
                // The verb until the first phase ("Downloading", "Verifying") arrives.
                Text(operation.reportedPhase ?? operation.kind.verb)
                    .contentTransition(.opacity)
            }
        }
        .font(Theme.Typography.secondary)
        .foregroundStyle(.brewTextSecondary)
        .lineLimit(2)
    }

    private func succeededText(now: Date) -> String {
        guard let date = operation.finishedAt else { return operation.kind.pastTense }
        let when = Formatters.relativeDateInSentence(date, now: now)
        return switch operation.kind {
        case .install, .bootstrap:
            String(localized: "Installed \(when)", bundle: #bundle,
                   comment: "The variable is a relative time such as “5 min ago”, “yesterday” or “on Jun 12, 2025”.")
        case .update, .maintenance:
            String(localized: "Updated \(when)", bundle: #bundle,
                   comment: "The variable is a relative time such as “5 min ago”, “yesterday” or “on Jun 12, 2025”.")
        case .uninstall:
            String(localized: "Removed \(when)", bundle: #bundle,
                   comment: "The variable is a relative time such as “5 min ago”, “yesterday” or “on Jun 12, 2025”.")
        }
    }
}

/// The app's icon, or the package manager's for its own operations.
public struct OperationIcon: View {
    let operation: BrewOperation
    let size: CGFloat

    @EnvironmentModel private var model

    public init(operation: BrewOperation, size: CGFloat) {
        self.operation = operation
        self.size = size
    }

    public var body: some View {
        if let id = operation.appID, let app = model.app(id) {
            AppIconView(app: app, size: size)
        } else if let id = operation.appID {
            AppIconView(request: ArtworkRequest(appID: id, name: operation.title), isCommandLine: id.kind == .formula, size: size)
        } else {
            SourceIcon(kind: sourceKind, size: size)
        }
    }

    private var sourceKind: SourceKind {
        guard let id = operation.sourceID else { return .homebrew }
        return model.sourceKind(of: id)
    }
}

// MARK: - Expert console

/// An operation's live output for expert mode. It follows new output until scrolled up; scrolling back to the
/// bottom resumes following.
public struct ConsoleView: View {
    private let operation: BrewOperation

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var followsOutput = true
    @State private var didCopy = false

    public init(operation: BrewOperation) {
        self.operation = operation
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            output
        }
        .background(.brewFill, in: .rect(cornerRadius: Theme.Radius.image, style: .continuous))
        .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text("Output", bundle: #bundle, comment: "Heading of a command’s output.").groupLabel()
            Spacer()
            Button {
                copyLog()
            } label: {
                Label(didCopy ? localized("Copied") : localized("Copy Log"),
                      systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    .labelStyle(.titleAndIcon)
                    .contentTransition(.opacity)
            }
            .buttonStyle(.brewText)
            .disabled(operation.log.isEmpty)
            .help(localized("Copy the full log"))
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.top, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.xs)
    }

    private var output: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if operation.log.isEmpty {
                    Text(operation.isFinished ? localized("No output") : localized("Waiting for output…"))
                        .font(Theme.Typography.console)
                        .foregroundStyle(.brewTextSecondary)
                }
                ForEach(operation.log) { line in
                    ConsoleLine(line: line)
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .onScrollPhaseChange { _, newPhase, context in
            switch newPhase {
            case .interacting, .tracking, .idle:
                followsOutput = isAtBottom(context.geometry)
            default:
                break
            }
        }
        .onChange(of: operation.log.last?.id) {
            guard followsOutput, !operation.isFinished else { return }
            position.scrollTo(edge: .bottom)
        }
    }

    private func isAtBottom(_ geometry: ScrollGeometry) -> Bool {
        let visibleBottom = geometry.contentOffset.y + geometry.containerSize.height
        let contentBottom = geometry.contentSize.height + geometry.contentInsets.bottom
        return visibleBottom >= contentBottom - 24
    }

    private func copyLog() {
        Clipboard.copy(operation.transcript)
        withBrewAnimation(Theme.Motion.fade) { didCopy = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withBrewAnimation(Theme.Motion.fade) { didCopy = false }
        }
    }
}

private struct ConsoleLine: View {
    let line: LogLine

    var body: some View {
        Text(verbatim: text)
            .font(line.stream == .command ? Theme.Typography.console.weight(.semibold) : Theme.Typography.console)
            .foregroundStyle(line.stream == .stderr || line.stream == .info ? Color.brewTextSecondary : Color.brewTextPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var text: String {
        let clean = ANSI.strip(line.text)
        return line.stream == .command ? "$ \(clean)" : clean
    }
}

#Preview("Operations") {
    let model = HopperyModel.preview(expertMode: true)
    let running = model.previewStartInstall(.cask("ghostty"))
    model.previewStartInstall(.cask("raycast"))
    return BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.rowGap) {
            ForEach(model.operations) { operation in
                OperationProgressView(operation: operation)
            }
            if let running {
                ConsoleView(operation: running)
                    .frame(height: 180)
            }
        }
        .frame(width: 420)
    }
    .frame(width: 1000, height: 420)
    .environment(model)
}
