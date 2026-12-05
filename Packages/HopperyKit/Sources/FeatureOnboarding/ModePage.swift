//
//  ModePage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Page 2, "How Do You Want to Use Hoppery?": Standard or Expert (`Preferences.expertMode`) as two cards side by
/// side, Standard recommended. Choosing Expert shows its one option right under its card, zerobrew in beta
/// (`HopperyModel.setSource`); choosing Standard turns zerobrew off again. Changes apply right away.
struct ModeStep: View {
    let flow: OnboardingFlow

    @EnvironmentModel private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Two equal cards across the column.
    private static let cardWidth = (OnboardingMetrics.columnWidth - Theme.Spacing.m) / 2

    var body: some View {
        let isExpert = model.preferences.expertMode

        VStack(alignment: .leading, spacing: 0) {
            StepHeader(String(localized: "How Do You Want to Use Hoppery?", bundle: #bundle),
                       lead: String(localized: "You can switch anytime in Settings.", bundle: #bundle))

            Grid(alignment: .topLeading, horizontalSpacing: Theme.Spacing.m, verticalSpacing: Theme.Spacing.m) {
                GridRow {
                    ChoiceCard(
                        title: String(localized: "Standard", bundle: #bundle),
                        detail: String(localized: "Apps only, without technical details.", bundle: #bundle),
                        systemImage: "square.grid.2x2",
                        badge: String(localized: "Recommended", bundle: #bundle),
                        isSelected: !isExpert
                    ) { choose(expert: false) }
                    .frame(width: Self.cardWidth)
                    .frame(maxHeight: .infinity)
                    ChoiceCard(
                        title: String(localized: "Expert", bundle: #bundle),
                        detail: String(localized: "Adds command line tools and shows the commands Hoppery runs.",
                                       bundle: #bundle),
                        systemImage: "terminal",
                        isSelected: isExpert
                    ) { choose(expert: true) }
                    .frame(width: Self.cardWidth)
                    .frame(maxHeight: .infinity)
                }
                if isExpert {
                    GridRow {
                        Color.clear
                            .gridCellUnsizedAxes([.horizontal, .vertical])
                        // The checkbox lines up with the card's text; the line under it may use the full width.
                        ZerobrewOption(flow: flow)
                            .padding(.leading, Theme.Spacing.cardPadding)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, OnboardingMetrics.groupTop)
        }
        .brewAnimation(Theme.Motion.smooth, value: isExpert)
    }

    private func choose(expert: Bool) {
        model.setExpertMode(expert)
        // zerobrew is in beta and only offered in expert mode: Standard doesn't set it up.
        if !expert { model.setSource(.zerobrew, enabled: false) }
        flow.modeChanged(expert: expert)
    }
}

/// Expert's one option under its card: zerobrew in beta, with what it does in a line under it.
private struct ZerobrewOption: View {
    let flow: OnboardingFlow

    @EnvironmentModel private var model

    var body: some View {
        Toggle(isOn: Binding(
            get: { flow.isEnabled(.zerobrew, model: model) },
            set: { model.setSource(.zerobrew, enabled: $0) }
        )) {
            // Each line at its own width: the checkbox measures a wrapping label by its first line.
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("Also use zerobrew (beta)", bundle: #bundle)
                    .font(OnboardingFont.body)
                    .foregroundStyle(OnboardingColor.text)
                    .fixedSize()
                Text("Installs command line tools faster.", bundle: #bundle)
                    .font(OnboardingFont.small)
                    .foregroundStyle(OnboardingColor.text2)
                    .fixedSize()
            }
        }
        .toggleStyle(.checkbox)
        .disabled(flow.rowState(for: .zerobrew, model: model).isBusy)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("2 Mode") {
    OnboardingView(onFinish: {}, flow: OnboardingFlow(step: .mode, detectsManagers: false))
        .environment(HopperyModel.preview(onboarded: false))
}

#Preview("2 Mode, expert, dark") {
    let model = HopperyModel.preview(expertMode: true, onboarded: false)
    return OnboardingView(onFinish: {}, flow: OnboardingFlow(step: .mode, detectsManagers: false))
        .environment(model)
        .preferredColorScheme(.dark)
}
