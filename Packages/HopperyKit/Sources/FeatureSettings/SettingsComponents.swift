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
