//
//  WelcomePage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Step 1: the app icon, "Welcome to Hoppery", one sentence and three things Hoppery does, each on one line of the
/// 488-point column.
struct WelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The visible squircle is 60 of the 64 points.
            BrewIcon(size: 60)
                .frame(width: 64, height: 64)

            StepHeader(
                String(localized: "Welcome to Hoppery", bundle: #bundle),
                lead: String(localized: "Find, install and update Mac apps. No account needed.", bundle: #bundle)
            )
            .padding(.top, 20)

            VStack(alignment: .leading, spacing: 22) {
                FeatureItem(
                    systemImage: "arrow.down.circle",
                    title: String(localized: "Install with one click", bundle: #bundle),
                    text: String(localized: "Pick an app and click Get. Hoppery installs it.", bundle: #bundle)
                )
                FeatureItem(
                    systemImage: "arrow.triangle.2.circlepath",
                    title: String(localized: "Update apps automatically", bundle: #bundle),
                    text: String(localized: "Apps update by themselves, even when Hoppery is closed.", bundle: #bundle)
                )
                FeatureItem(
                    systemImage: "trash",
                    title: String(localized: "Remove apps completely", bundle: #bundle),
                    text: String(localized: "Uninstall moves an app and its leftover files to the Trash.",
                                 bundle: #bundle)
                )
            }
            .frame(maxWidth: OnboardingMetrics.columnWidth, alignment: .leading)
            .padding(.top, Theme.Spacing.xxl)
        }
    }
}

/// A 22-point symbol in the accent text color, a short title and one sentence.
private struct FeatureItem: View {
    let systemImage: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color.brewGoldText)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title)
                    .font(OnboardingFont.rowTitle)
                    .foregroundStyle(OnboardingColor.text)
                Text(text)
                    .font(OnboardingFont.body)
                    .foregroundStyle(OnboardingColor.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("1 Welcome") {
    OnboardingView(onFinish: {}, flow: OnboardingFlow(step: .welcome, detectsManagers: false))
        .environment(HopperyModel.previewFirstLaunch())
}

#Preview("1 Welcome, dark") {
    OnboardingView(onFinish: {}, flow: OnboardingFlow(step: .welcome, detectsManagers: false))
        .environment(HopperyModel.previewFirstLaunch())
        .preferredColorScheme(.dark)
}
