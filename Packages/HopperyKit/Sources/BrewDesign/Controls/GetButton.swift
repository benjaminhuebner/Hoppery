//
//  GetButton.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import BrewCore
import SwiftUI

/// The action button for an app, following `model.installState(for:)`: Get and Update in the action color, Open
/// bordered, "Installed" for a command line tool, a "Waiting" outline while queued, and while working a pill that
/// fills with liquid to the real progress (a click cancels). `.large` adds a glyph beside the word.
///
/// When an install or update succeeds, the liquid reaches the top, the foam swells once, a few bubbles rise and it
/// morphs to the installed face; a cancel or failure drains the liquid. With Reduce Motion these are crossfades.
/// Idle buttons are plain views: no timeline, no canvas. The row or tile around it carries `AppContextMenu`.
///
/// ```swift
/// GetButton(app: app)                   // rows and cards
/// GetButton(app: app, size: .large)     // product page
/// ```
public struct GetButton: View {
    /// What plays once the work ends: the glass fills and foams, or the liquid drains.
    private enum Finale: Hashable {
        case success(awaitingInstalled: Bool)
        case drain
    }

    private let app: CatalogApp
    private let size: PillSize
    private let showsInstalledMark: Bool

    @EnvironmentModel private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Overrides the state while the completion or drain plays.
    @State private var finale: Finale?
    // The state the pill presents. It follows the model through `follow(_:)`, which decides the finale in the same
    // update, so the body never sees "no longer busy" without one (the liquid would pour in again from empty).
    @State private var shown: InstallState?
    // The state the pill came into view with, until the first change. Boxed: writing `shown` for it would redraw
    // every new pill once, dozens of times a second in a scrolling list.
    @State private var first = FirstState()
    // Whether a label face is the real button: a pill that comes into view while the page scrolls is a picture of
    // it until the page rests (`PillStandIn`).
    @State private var isLive = !ScrollActivity.shared.isScrollingNow
    // Set when the pill turned into liquid on screen, so the liquid rises from empty.
    @State private var pourIntro = false
    @State private var burstStart: Date?

    /// - Parameter showsInstalledMark: say "Installed" for an item that can't be opened. Pass false in a list of
    ///   installed things; the pill's footprint stays.
    public init(app: CatalogApp, size: PillSize = .small, showsInstalledMark: Bool = true) {
        self.app = app
        self.size = size
        self.showsInstalledMark = showsInstalledMark
    }

    public var body: some View {
        let live = model.installState(for: app.id)
        let state = shown ?? first.value ?? live
        let face = face(for: state)
        ZStack {
            if face == .installed {
                InstalledMark(size: size)
                    .opacity(showsInstalledMark ? 1 : 0)
                    .transition(.opacity)
            } else if face.isLabel, !isLive, PillStandIn.covers(face, size: size) {
                PillStandIn(face: face, size: size) { perform(face) }
                    .transition(.identity)
            } else if face.isLabel {
                NativeGetButton(face: face, size: size) { perform(face) }
                .modifier(OptionalHelp(text: helpText(for: face)))
                .transition(isLive ? .opacity : .identity)
            } else {
                Button { perform(face) } label: {
                    GetPillFace(face: face, size: size, pourIntro: pourIntro)
                }
                .buttonStyle(GetPressStyle())
                .disabled(!face.isEnabled)
                // The text changes, the view stays: wrapping the pill in a conditional tooltip would rebuild it
                // when the install ends, and the liquid would pour in a second time.
                .help(helpText(for: face))
                .transition(.opacity)
            }
        }
        .fixedSize()
        .overlay(alignment: .top) {
            if let burstStart {
                CompletionBubbles(start: burstStart)
                    .frame(width: size.minWidth)
                    .offset(y: -CompletionBubbles.height)
            }
        }
        .animation(animation(for: face), value: face)
        .background {
            if !isLive { PageRestObserver { isLive = true } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(face == .installed ? [] : .isButton)
        .accessibilityLabel(accessibilityLabel(for: face))
        .accessibilityValue(accessibilityValue(for: face))
        .accessibilityAction { perform(face) }
        .onChange(of: live, initial: true) { _, new in follow(new) }
        .task(id: finale) { await playFinale() }
        .task(id: burstStart) { await clearBurst() }
    }

    // MARK: State → face

    private func face(for state: InstallState) -> GetFace {
        if let finale {
            switch finale {
            case .success: return .full
            case .drain: return .draining
            }
        }
        switch state {
        case .notInstalled:
            return .get(enabled: model.missingManager(for: app) == nil)
        case .queued:
            return .queued
        case .working(_, let progress):
            return .pouring(progress)
        case .installed:
            return isOpenable ? .open : .installed
        case .updateAvailable:
            return .update
        case .installedExternally:
            return .open
        }
    }

    private var isOpenable: Bool {
        guard !app.isCommandLine else { return false }
        return model.canOpen(app.id) || model.installedPackage(for: app.id)?.appPath != nil
    }

    private func perform(_ face: GetFace) {
        switch face {
        case .get: model.install(app.id)
        case .open: model.open(app.id)
        case .update: model.update(app.id)
        case .queued, .pouring:
            if let operation = model.activeOperation(for: app.id) { model.cancel(operation) }
        case .installed, .full, .draining: break
        }
    }

    // MARK: Transitions

    private func follow(_ new: InstallState) {
        guard let old = shown ?? first.value else {
            first.value = new
            return
        }
        guard old != new else { return }
        handleTransition(from: old, to: new)
        shown = new
    }

    private func handleTransition(from old: InstallState, to new: InstallState) {
        if !old.isBusy, new.isBusy {
            pourIntro = true
            finale = nil
            return
        }
        guard old.isBusy else {
            // The installed list caught up after a successful install: finish the celebration now.
            if case .success(awaitingInstalled: true) = finale, new.isInstalled {
                finale = .success(awaitingInstalled: false)
            }
            return
        }
        guard !new.isBusy else {
            if case .queued = old, case .working = new { pourIntro = true }
            return
        }
        let kind: OperationKind? = switch old {
        case .working(let kind, _), .queued(let kind): kind
        default: nil
        }
        let wasPouring: Bool = if case .working = old { true } else { false }
        let succeeded = model.operations.last { $0.appID == app.id }?.state == .succeeded

        if succeeded, kind == .install || kind == .update {
            // The installed list may refresh a moment later; keep the glass full until it does.
            finale = .success(awaitingInstalled: !new.isInstalled)
        } else if wasPouring {
            // Cancelled, failed, or removed: the liquid drains.
            finale = .drain
        } else {
            finale = nil
        }
    }

    private func playFinale() async {
        guard let finale else { return }
        switch finale {
        case .success(let awaitingInstalled):
            if awaitingInstalled {
                // Give up waiting after 20 s (the refresh failed or the app isn't listed).
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
            } else if !reduceMotion {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                burstStart = .now
            }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 420))
            guard !Task.isCancelled else { return }
        case .drain:
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
        }
        // Changing `finale` cancels this task (it's the task's id), so this is the last step.
        pourIntro = false
        self.finale = nil
    }

    private func clearBurst() async {
        guard burstStart != nil else { return }
        try? await Task.sleep(for: .seconds(CompletionBubbles.duration + 0.05))
        guard !Task.isCancelled else { return }
        burstStart = nil
    }

    private func animation(for face: GetFace) -> Animation {
        if reduceMotion { return Theme.Motion.crossfade }
        switch face {
        case .pouring: return Theme.Motion.liquid
        case .full: return .spring(duration: 0.35, bounce: 0)
        case .draining: return Theme.Motion.drain
        default: return Theme.Motion.smooth
        }
    }

    // MARK: Help, accessibility

    private func helpText(for face: GetFace) -> String {
        switch face {
        case .get(enabled: false):
            "Requires \(model.missingManager(for: app)?.displayName ?? "a package manager")"
        case .queued, .pouring: "Cancel"
        default: ""
        }
    }

    private func accessibilityLabel(for face: GetFace) -> String {
        switch face {
        case .get: "Get \(app.name)"
        case .open: "Open \(app.name)"
        case .update: "Update \(app.name)"
        case .installed: "\(app.name) is installed"
        case .queued: "\(app.name) is waiting. Cancel"
        case .pouring: "\(app.name) is in progress. Cancel"
        case .full: "\(app.name) is installed"
        case .draining: "Get \(app.name)"
        }
    }

    private func accessibilityValue(for face: GetFace) -> String {
        switch face {
        case .pouring(let progress?): Formatters.percent(progress)
        case .pouring(nil): "In progress"
        case .get(enabled: false): "Unavailable"
        default: ""
        }
    }
}

// MARK: - Previews

#Preview("Get button, live") {
    let model = HopperyModel.preview(expertMode: true)
    return BrewPreviewPair {
        VStack(alignment: .trailing, spacing: Theme.Spacing.m) {
            ForEach(["ghostty", "firefox", "rectangle", "iterm2", "jq", "wget"], id: \.self) { token in
                let app = SampleData.app(token)
                HStack {
                    Text(app.name).rowTitle()
                    Spacer()
                    GetButton(app: app)
                }
            }
            GetButton(app: SampleData.app("raycast"), size: .large)
        }
        .frame(width: 260)
    }
    .frame(width: 700, height: 360)
    .environment(model)
}

/// A pill's first install state, boxed so that setting it doesn't redraw the pill (`GetButton.first`).
@MainActor
private final class FirstState {
    var value: InstallState?
}
