//
//  UninstallHopperySheet.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.11.26.
//

import AppKit
import BrewCore
import BrewDesign
import SwiftUI

/// Uninstall Hoppery: the steps this Mac needs (`SelfUninstalling.plan()`) and what stays, then each step's progress.
/// A failed step stops the rest, and Try Again goes on from there; after the last step Hoppery quits. Shown on the
/// main window, which is tall enough for it.
public struct UninstallHopperySheet: View {
    @EnvironmentModel private var model

    public init() {}

    public var body: some View {
        let uninstall = model.selfUninstall
        let phase = uninstall.phase
        let isWorking = phase == .running || phase == .finished
        let waitReason = isWorking ? nil : (model.selfUninstallWaitReason ?? uninstall.refusal)

        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            HStack(alignment: .top, spacing: Theme.Spacing.l) {
                HopperyIcon(size: 56)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(title(phase))
                        .panelTitle()
                        .fixedSize(horizontal: false, vertical: true)
                    Text(explanation(phase))
                        .font(Theme.Typography.body)
                        .foregroundStyle(.brewTextSecondary)
                        .lineSpacing(Theme.Typography.bodyLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !uninstall.steps.isEmpty {
                StepList(steps: uninstall.steps, showsProgress: phase != .ready) { uninstall.state(of: $0) }
            }

            Text(staysText)
                .font(Theme.Typography.body)
                .foregroundStyle(.brewTextSecondary)
                .lineSpacing(Theme.Typography.bodyLineSpacing)
                .fixedSize(horizontal: false, vertical: true)

            if let waitReason {
                InlineNotice(waitReason, style: .warning)
            }

            HStack(spacing: Theme.Spacing.m) {
                Spacer()
                Button("Cancel", role: .cancel) { model.dismissSelfUninstall() }
                    .pillButton(.neutral, size: .large)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                // Not the default button: Return never starts removing Hoppery.
                Button(uninstall.hasFailedStep ? "Try Again" : "Uninstall", role: .destructive, action: start)
                    .pillButton(.destructive, size: .large)
                    .disabled(isWorking || uninstall.steps.isEmpty || model.selfUninstallWaitReason != nil)
            }
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.xl)
        .frame(width: 480)
        .background(Color.brewSurfaceRaised)
        .brewAnimation(Theme.Motion.fade, value: phase)
        .task { await model.prepareSelfUninstall() }
        .onChange(of: phase) { _, phase in
            // No window restoration while the steps run, so AppKit doesn't write state into the folder being
            // removed; on again otherwise, since a window that wasn't restorable at quit doesn't reopen at launch.
            let restorable = phase != .running && phase != .finished
            NSApplication.shared.windows.forEach { $0.isRestorable = restorable }
        }
        .onDisappear {
            if model.selfUninstall.phase != .finished { NSApplication.shared.windows.forEach { $0.isRestorable = true } }
        }
    }

    // MARK: Wording

    private func title(_ phase: SelfUninstall.Phase) -> String {
        switch phase {
        case .ready: "Uninstall Hoppery?"
        case .running: "Uninstalling Hoppery…"
        case .failed: "Hoppery Couldn’t Finish Uninstalling"
        case .finished: "Hoppery Is Uninstalled"
        }
    }

    private func explanation(_ phase: SelfUninstall.Phase) -> String {
        switch phase {
        case .ready, .running: "This removes Hoppery and what it added:"
        case .failed: "One step didn’t work. Nothing after it was removed."
        case .finished: "Hoppery is in the Trash and quits now."
        }
    }

    /// zerobrew is named only in expert mode or while it is turned on.
    private var staysText: String {
        let namesZerobrew = model.preferences.expertMode || model.source(SourceKind.zerobrew.sourceID)?.isEnabled == true
        let managers = [SourceKind.homebrew, .zerobrew]
            .filter { $0 != .zerobrew || namesZerobrew }
            .filter { model.managerStatus[$0]?.isInstalled == true }
            .map(\.displayName)
        let apps = "Your apps stay and keep working"
        switch managers.count {
        case 0: return apps + "."
        case 1: return apps + ", and so does \(managers[0])."
        default: return apps + ", and so do \(managers.englishList)."
        }
    }

    // MARK: Running

    /// Runs the steps, or goes on from the failed one. Quits with `exit`, not `NSApplication.terminate`, which would
    /// write window state back into the preferences and the folder that were just removed.
    private func start() {
        Task {
            await model.uninstallHoppery()
            guard model.selfUninstall.phase == .finished else { return }
            // Long enough to see the last checkmark.
            try? await Task.sleep(for: .milliseconds(1200))
            exit(EXIT_SUCCESS)
        }
    }
}

extension SelfUninstall {
    /// A step failed; the button tries again from there.
    fileprivate var hasFailedStep: Bool {
        if case .failed = phase { return true }
        return false
    }
}

/// What each step removes and, while they run, whether it's done.
private struct StepList: View {
    let steps: [SelfUninstallStep]
    let showsProgress: Bool
    let state: (SelfUninstallStep) -> SelfUninstall.StepState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                StepRow(step: step, state: state(step), showsProgress: showsProgress)
                if step != steps.last {
                    Divider().padding(.leading, StepRow.textInset)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .cardChrome()
    }
}

private struct StepRow: View {
    let step: SelfUninstallStep
    let state: SelfUninstall.StepState
    let showsProgress: Bool

    /// Where the text starts, and the hairlines with it.
    static let textInset: CGFloat = StepSymbol.size + Theme.Spacing.m

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            StepSymbol(step: step)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                    .font(Theme.Typography.body)
                    .foregroundStyle(.brewTextPrimary)
                // One line per step to keep the sheet short; what a step means is its tooltip.
                if case .failed(let message) = state {
                    Text(message)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.brewDanger)
                        .textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Spacing.s)
            if showsProgress {
                StepStatus(state: state)
            }
        }
        .padding(.vertical, Theme.Spacing.s)
        .contentShape(.rect)
        .help(step.detail)
        .accessibilityElement(children: .combine)
        .accessibilityHint(step.detail)
        .accessibilityValue(showsProgress ? state.accessibilityValue : "")
    }
}

private struct StepSymbol: View {
    let step: SelfUninstallStep

    static let size: CGFloat = 20

    var body: some View {
        Group {
            if step == .application {
                HopperyIcon(size: Self.size)
            } else {
                Image(systemName: step.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(.brewTextSecondary)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}

private struct StepStatus: View {
    let state: SelfUninstall.StepState

    var body: some View {
        Group {
            switch state {
            case .waiting:
                Image(systemName: "circle")
                    .foregroundStyle(.brewTextSecondary)
            case .running:
                ProgressView()
                    .controlSize(.small)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.brewTextSecondary)
                    .transition(.opacity)
            case .failed:
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.brewDanger)
            }
        }
        .font(.system(size: 15))
        .frame(width: StepSymbol.size, height: StepSymbol.size)
        .brewAnimation(Theme.Motion.snappy, value: state)
        .accessibilityHidden(true)
    }
}

private struct HopperyIcon: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension SelfUninstallStep {
    fileprivate var title: String {
        switch self {
        case .updater: "Background updater"
        case .savedPassword: "Saved password"
        case .touchID: "Touch ID for your password"
        case .helper: "Hoppery’s helper"
        case .userFiles: "Settings and data"
        case .application: "Hoppery"
        }
    }

    fileprivate var detail: String {
        switch self {
        case .updater: "Updates your apps while Hoppery is closed."
        case .savedPassword: "The password Hoppery’s helper kept."
        case .touchID: "Only Hoppery’s setting. Unlocking your Mac with Touch ID stays."
        case .helper: "Does the steps that need your password."
        case .userFiles: "Sources go to the Trash. Settings and caches are deleted."
        case .application: "Goes to the Trash, then Hoppery quits."
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .updater: "arrow.triangle.2.circlepath"
        case .savedPassword: "key"
        case .touchID: "touchid"
        case .helper: "lock.shield"
        case .userFiles: "folder"
        case .application: "app"
        }
    }
}

extension SelfUninstall.StepState {
    fileprivate var accessibilityValue: String {
        switch self {
        case .waiting: "Waiting"
        case .running: "Removing"
        case .done: "Removed"
        case .failed(let message): "Failed: \(message)"
        }
    }
}

/// "Uninstall Hoppery…" in the app menu: opens the uninstall sheet on the main window.
public struct UninstallHopperyCommand: View {
    private let model: HopperyModel
    @Environment(\.openWindow) private var openWindow

    public init(model: HopperyModel) {
        self.model = model
    }

    public var body: some View {
        Button("Uninstall Hoppery…") {
            model.requestSelfUninstall()
            openWindow(id: "main")
        }
    }
}

#Preview("Uninstall Hoppery") {
    UninstallHopperySheet()
        .environment(HopperyModel.preview())
}

#Preview("Uninstall Hoppery, dark") {
    UninstallHopperySheet()
        .environment(HopperyModel.preview())
        .preferredColorScheme(.dark)
}
