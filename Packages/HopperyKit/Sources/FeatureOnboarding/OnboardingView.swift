//
//  OnboardingView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// First-launch onboarding sheet: the beer glass on the left fills as the user goes along, one `OnboardingStep` page
/// on the right. Return presses the accent button, ⌘[ goes back, Esc does nothing; "Start Using Hoppery" completes
/// the onboarding and calls `onFinish`.
public struct OnboardingView: View {
    private let onFinish: () -> Void
    private let onChooseApps: ((MacAppList) -> Void)?
    @State private var flow: OnboardingFlow
    /// 620 points, or what this screen has room for (`OnboardingMetrics.fittingHeight`).
    @State private var height = OnboardingMetrics.fittingHeight()

    @EnvironmentModel private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameters:
    ///   - preferences: an interrupted first run resumes at its saved page.
    ///   - onChooseApps: shows another Mac's app list after onboarding; with it, the last page offers that list.
    ///   - onFinish: called once onboarding is completed; dismiss the sheet here.
    public init(resuming preferences: Preferences, onChooseApps: ((MacAppList) -> Void)? = nil,
                onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        self.onChooseApps = onChooseApps
        let flow: OnboardingFlow
        #if DEBUG
        // `-onboardingStep 0…5` opens a page directly.
        if UserDefaults.standard.object(forKey: "onboardingStep") != nil {
            flow = OnboardingFlow(
                step: OnboardingStep(rawValue: UserDefaults.standard.integer(forKey: "onboardingStep")) ?? .welcome
            )
        } else {
            flow = OnboardingFlow(resuming: preferences)
        }
        #else
        flow = OnboardingFlow(resuming: preferences)
        #endif
        flow.canOfferApps = onChooseApps != nil
        self.flow = flow
    }

    /// How high the store window has to be while the onboarding is up: the sheet and the window's own parts around
    /// it (690 points wherever the screen has them).
    public static var windowHeight: CGFloat {
        OnboardingMetrics.fittingHeight() + OnboardingMetrics.windowChrome
    }

    /// Starts from a prepared flow (previews).
    init(onFinish: @escaping () -> Void, flow: OnboardingFlow) {
        self.onFinish = onFinish
        self.onChooseApps = nil
        self.flow = flow
    }

    public var body: some View {
        let alternative = flow.alternative(model)
        let progress = flow.permissionProgress(model)
        HStack(spacing: 0) {
            BeerPanel(level: flow.glassLevel(model))

            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    ScrollView {
                        // Every step starts at the same height, so Continue doesn't make the title jump. A step
                        // taller than the room scrolls.
                        stepContent
                            .padding(.top, progress.isEmpty
                                ? OnboardingMetrics.contentTop : OnboardingMetrics.contentTopUnderProgress)
                            .padding(.horizontal, OnboardingMetrics.contentMargin)
                            // A permission page keeps the line above the footer free.
                            .padding(.bottom, alternative == nil
                                ? OnboardingMetrics.contentBottom : OnboardingMetrics.alternativeRoom)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: height - OnboardingMetrics.footerHeight,
                                alignment: .topLeading
                            )
                            // The way on without the page's permission: always at the same place, right above the
                            // footer, whatever the page shows above it.
                            .overlay(alignment: .bottomLeading) {
                                if let alternative {
                                    PermissionAlternativeLine(alternative: alternative) {
                                        flow.chooseAlternative(model)
                                    }
                                    .padding(.horizontal, OnboardingMetrics.contentMargin)
                                    .padding(.bottom, Theme.Spacing.s)
                                    .transition(.opacity)
                                }
                            }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(flow.step)
                    .transition(StepTransition(motion: flow.motion, reduceMotion: reduceMotion))

                    // Outside the page, so it stays while the permission pages change under it.
                    if !progress.isEmpty {
                        PermissionProgress(items: progress)
                            .padding(.top, OnboardingMetrics.progressTop)
                            .padding(.horizontal, OnboardingMetrics.contentMargin)
                            .padding(.bottom, Theme.Spacing.s)
                            .background(OnboardingColor.window)
                            .brewAnimation(.smooth(duration: 0.5), value: progress)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                footer
            }
        }
        .frame(width: OnboardingMetrics.size.width, height: height)
        .background(OnboardingColor.window)
        .tint(Color.accentColor)
        .interactiveDismissDisabled()
        .onExitCommand {}
        .task {
            flow.prepare(model)
            // No permission is checked here: the app data check can bring up macOS's question, and a refused App
            // Management check posts a notification. Each page checks its own permission, where it explains it.
            // Full Disk Access is the exception: nothing asks, and once it is on the page is left out.
            if model.appDataNeedsFullDiskAccess { await model.refreshAppDataAccess(askIfNeeded: false) }
            await flow.detectIfNeeded(model)
            // A run carried on after a relaunch is already past the password page: what the quit interrupted
            // (Homebrew being installed) starts again here, not only at the next page.
            if flow.step >= .password { await flow.startSetup(model) }
        }
        // Homebrew starts installing as soon as it can without a password, pages before the last one.
        .onChange(of: flow.step) { _, step in
            if step >= .password { Task { await flow.startSetup(model) } }
        }
        #if DEBUG
        .task {
            // `-onboardingAutoAdvance 4` continues every 4 seconds up to the last step and then goes back the same
            // way.
            let interval = UserDefaults.standard.double(forKey: "onboardingAutoAdvance")
            guard interval > 0 else { return }
            while !Task.isCancelled, !flow.isLastStep {
                try? await Task.sleep(for: .seconds(interval))
                if flow.canContinue(model) { flow.goForward(model) }
            }
            while !Task.isCancelled, !flow.isFirstStep {
                try? await Task.sleep(for: .seconds(interval))
                flow.goBack()
            }
        }
        #endif
    }

    @ViewBuilder
    private var stepContent: some View {
        switch flow.step {
        case .welcome: WelcomeStep()
        case .mode: ModeStep(flow: flow)
        case .password: PasswordStep(flow: flow)
        case .appManagement: AppManagementStep(flow: flow)
        case .appData: AppDataStep(flow: flow)
        case .setup: SetupStep(flow: flow) { finish(choosing: $0) }
        }
    }

    // MARK: - Footer

    /// Back on the left, the dots centered, the page's one accent button on the right.
    private var footer: some View {
        let steps = flow.steps
        let action = flow.permissionAction(model)
        return FooterLayout(spacing: Theme.Spacing.m) {
            HStack(spacing: 0) {
                if !flow.isFirstStep {
                    Button(localized("Back")) { flow.goBack() }
                        .capsuleButton()
                        .keyboardShortcut("[", modifiers: .command)
                        .help(localized("Go back (⌘[)"))
                        .transition(.opacity)
                }
            }
            StepDots(count: steps.count, current: steps.firstIndex(of: flow.step) ?? 0)
            HStack(spacing: 0) {
                if let action {
                    Button {
                        flow.performPermissionAction(model)
                    } label: {
                        AccentButtonLabel(action.title)
                    }
                    .accentCapsuleButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!action.isEnabled)
                    .id(action.title)
                } else {
                    Button {
                        if flow.isLastStep { finish() } else { flow.goForward(model) }
                    } label: {
                        AccentButtonLabel(continueTitle)
                    }
                    .accentCapsuleButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!flow.canContinue(model))
                    // A new button when the label changes: with keyboard navigation turned on, macOS 26 kept the
                    // focus ring at the old "Continue" size while the button grew to "Start Using Hoppery".
                    .id(continueTitle)
                }
            }
        }
        .padding(.horizontal, OnboardingMetrics.contentMargin)
        .padding(.bottom, OnboardingMetrics.footerBottom)
        .frame(height: OnboardingMetrics.footerHeight)
        .brewAnimation(Theme.Motion.smooth, value: flow.step)
        .brewAnimation(Theme.Motion.smooth, value: action)
    }

    /// "Start Using Hoppery" on the last page; while something still installs there, "Setting Up…".
    private var continueTitle: String {
        guard flow.isLastStep else { return String(localized: "Continue", bundle: #bundle) }
        return flow.canContinue(model)
            ? String(localized: "Start Using Hoppery", bundle: #bundle)
            : String(localized: "Setting Up…", bundle: #bundle)
    }

    /// - Parameter mac: the other Mac whose apps the user chose to look at on the last page; its list opens once
    ///   the onboarding is gone.
    private func finish(choosing mac: MacAppList? = nil) {
        flow.complete(model)
        if let mac { onChooseApps?(mac) }
        onFinish()
    }
}

/// Steps slide sideways with a fade: forward enters from the trailing side, back from the leading side.
/// With Reduce Motion they only fade.
private struct StepTransition: Transition {
    let motion: StepMotion
    let reduceMotion: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .offset(x: offset(for: phase))
    }

    private func offset(for phase: TransitionPhase) -> CGFloat {
        guard !reduceMotion else { return 0 }
        // Read at transition time, so the outgoing step moves the right way after a change of direction.
        let distance: CGFloat = motion.isForward ? 32 : -32
        switch phase {
        case .willAppear: return distance
        case .didDisappear: return -distance
        case .identity: return 0
        }
    }
}

/// The footer's row: the leading part, the dots and the trailing part. The dots sit in the middle unless a long
/// trailing button (a translated "Open System Settings") would reach them; then they move left, keeping `spacing`.
private struct FooterLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let leading = subviews[0].sizeThatFits(.unspecified)
        let dots = subviews[1].sizeThatFits(.unspecified)
        let trailing = subviews[2].sizeThatFits(.unspecified)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(leading))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                          proposal: ProposedViewSize(trailing))
        let centered = bounds.midX - dots.width / 2
        let latest = bounds.maxX - trailing.width - spacing - dots.width
        let earliest = bounds.minX + leading.width + (leading.width > 0 ? spacing : 0)
        subviews[1].place(at: CGPoint(x: max(min(centered, latest), earliest), y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(dots))
    }
}

/// Where the user is: one 7-point dot per step, the current one in the accent color. Not clickable, because a step
/// may need something done before the next one.
private struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { step in
                Circle()
                    .fill(step == current ? Color.accentColor : Color.brewTextTertiary)
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("Step \(current + 1) of \(count)"))
    }
}

#Preview("Onboarding") {
    OnboardingView(onFinish: {}, flow: OnboardingFlow())
        .environment(HopperyModel.previewFirstLaunch())
}

#Preview("Onboarding, dark") {
    OnboardingView(onFinish: {}, flow: OnboardingFlow())
        .environment(HopperyModel.previewFirstLaunch())
        .preferredColorScheme(.dark)
}
