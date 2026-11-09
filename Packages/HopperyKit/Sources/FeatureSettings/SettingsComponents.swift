//
//  SettingsComponents.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.09.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

// Building blocks shared by the settings panes and the Homebrew page.

/// A short status line inside a settings row or a sheet: a symbol plus one short sentence.
struct InlineNotice: View {
    enum Style: Hashable {
        case warning
        case info
        case error

        var symbol: String {
            switch self {
            case .warning: "exclamationmark.triangle.fill"
            case .info: "info.circle"
            case .error: "xmark.octagon.fill"
            }
        }

        var accessibilityPrefix: String {
            switch self {
            case .warning: "Warning"
            case .info: "Note"
            case .error: "Error"
            }
        }

        var symbolStyle: Color {
            switch self {
            case .warning: .brewWarning
            case .info: .brewTextSecondary
            case .error: .brewDanger
            }
        }
    }

    private let text: String
    private let style: Style

    init(_ text: String, style: Style) {
        self.text = text
        self.style = style
    }

    var body: some View {
        Label {
            Text(text)
                .font(Theme.Typography.secondary)
                .foregroundStyle(style == .info ? Color.brewTextSecondary : Color.brewTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } icon: {
            Image(systemName: style.symbol)
                .foregroundStyle(style.symbolStyle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(style.accessibilityPrefix): \(text)")
    }
}

/// A running operation inside a settings row: phase and percent over a progress bar, and a cancel button.
struct InlineOperationProgress: View {
    let operation: BrewOperation

    @EnvironmentModel private var model

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Text(phase)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    Spacer(minLength: Theme.Spacing.xs)
                    if operation.isRunning, let progress = operation.progress {
                        Text(Formatters.percent(progress))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: progress))
                    }
                }
                .font(Theme.Typography.caption)
                .foregroundStyle(.brewTextSecondary)
                LiquidProgressBar(value: operation.state == .queued ? 0 : operation.progress)
            }
            .frame(width: 140)
            Button {
                model.cancel(operation)
            } label: {
                Label("Cancel", systemImage: "xmark.circle.fill")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.brewTextSecondary)
            .help("Cancel")
            .accessibilityLabel("Cancel \(operation.kind.verb.lowercased()) \(operation.title)")
        }
        .layoutPriority(1)
        .accessibilityElement(children: .contain)
        .accessibilityValue(operation.progress.map(Formatters.percent) ?? phase)
    }

    private var phase: String {
        if operation.state == .queued { return "Waiting" }
        return operation.reportedPhase ?? operation.kind.verb
    }
}

/// Selectable monospaced text for paths and commands (expert mode).
struct CodeText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(verbatim: text)
            .font(Theme.Typography.console)
            .foregroundStyle(.brewTextSecondary)
            .textSelection(.enabled)
            .lineLimit(2)
            .truncationMode(.middle)
    }
}

// MARK: - Helpers

extension HopperyModel {
    /// Why the taps `names` can't be removed yet: removing a tap whose apps are installed would leave them without
    /// updates. nil when none of them has installed apps.
    func tapRemovalBlocker(_ names: [String]) -> String? {
        let blocked = names.compactMap { name -> (sentence: String, count: Int)? in
            let installed = installedPackages(fromTap: name).map(self.displayName(of:))
            guard !installed.isEmpty else { return nil }
            let verb = installed.count == 1 ? "comes" : "come"
            return ("\(installed.englishList) \(verb) from \(name).", installed.count)
        }
        guard !blocked.isEmpty else { return nil }
        let appCount = blocked.reduce(0) { $0 + $1.count }
        let sentences = blocked.map(\.sentence).joined(separator: " ")
        return sentences + (appCount == 1 ? " Remove it first." : " Remove them first.")
    }

    /// Clears the catalog data and pictures on disk and the decoded images in memory, then loads the apps again.
    func clearCatalogCache() async {
        await services.catalog.clearCache()
        await services.artwork.clearCache()
        ImageCache.shared.removeAll()
        ImageMetrics.forgetHeadlines()
        await refreshCatalog(policy: .reload)
    }
}

extension View {
    /// A tooltip only when there is one.
    @ViewBuilder
    func help(ifAny text: String?) -> some View {
        if let text {
            help(text)
        } else {
            self
        }
    }

    /// The confirmation for removing the formulae nothing uses any more.
    /// - Parameter noun: the mode's word for a formula (`Preferences.noun(for:)`).
    func unneededToolsRemovalDialog(isPresented: Binding<Bool>, count: Int, noun: KindNoun,
                                    remove: @escaping () -> Void) -> some View {
        confirmationDialog("Remove \(noun.count(count))?", isPresented: isPresented) {
            Button("Remove", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These came with \(noun.plural) you removed. Keep them if you use them in Terminal.")
        }
    }
}
