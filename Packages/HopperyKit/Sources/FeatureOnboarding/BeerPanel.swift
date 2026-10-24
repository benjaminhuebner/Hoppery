//
//  BeerPanel.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import AppKit
import SwiftUI

/// The left side of the onboarding window: a glass that fills with beer as the setup goes on. `level` says how full
/// it is; at 1 the beer reaches the top with the head running out of the frame.
///
/// Raising the level pours: the beer rises, the head grows and then settles back, and the bubbles rise faster while
/// it lasts (`GlassMotion`). At rest the head keeps a light, slow motion (`GlassDrawing.activity`). Lowering the level
/// (Back) lets the beer sink without a pour. The first glass is poured while the window opens.
///
/// The bubbles (`BubbleField`): chains of tiny bubbles from five fixed points at the bottom, free bubbles from 3 to 13
/// points where larger ones rise faster, a slight sideways sway, slight growth while rising, a blurred back layer for
/// depth and small pops under the foam.
///
/// The animation runs only while the panel is on screen and its window is visible, at 60 frames a second while a pour
/// lasts and 30 at rest. With Reduce Motion the glass shows the level as one still frame.
struct BeerPanel: View {
    /// How full the glass is, 0…1.
    let level: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOnScreen = false
    @State private var isWindowVisible = true
    /// The change of level under way, or the last one. Nil until the panel appeared.
    @State private var motion: GlassMotion?
    /// True while a change of level runs (`GlassMotion.duration` from its start).
    @State private var isPouring = true

    /// The glass starts this much emptier than its first level and is poured up to it.
    private static let firstPour = 0.24

    #if DEBUG
    private static let ignoresWindowVisibility = OnboardingDebug.glassAlwaysOn
    #else
    private static let ignoresWindowVisibility = false
    #endif

    var body: some View {
        let isAnimating = !reduceMotion && isOnScreen && (isWindowVisible || Self.ignoresWindowVisibility)
        TimelineView(.animation(minimumInterval: isPouring ? 1.0 / 60 : 1.0 / 30, paused: !isAnimating)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            if reduceMotion {
                BeerGlass(state: GlassState(level: level), time: 0, moves: false)
            } else {
                BeerGlass(
                    state: motion?.state(at: now) ?? GlassState(level: max(level - Self.firstPour, 0)),
                    time: now
                )
            }
        }
        .frame(width: OnboardingMetrics.panelWidth)
        .frame(maxHeight: .infinity)
        .background(OnboardingColor.glass)
        .clipped()
        .background(WindowVisibilityReader { isWindowVisible = $0 })
        .onAppear {
            isOnScreen = true
            guard motion == nil else { return }
            // The first glass is poured once the sheet has opened.
            motion = GlassMotion(
                from: GlassState(level: max(level - Self.firstPour, 0)),
                to: level,
                start: Date.timeIntervalSinceReferenceDate + 0.35
            )
        }
        .onDisappear { isOnScreen = false }
        .task(id: motion?.start) {
            // 60 frames a second while the beer rises and the head settles, then 30.
            guard let start = motion?.start else { return }
            isPouring = true
            let remaining = start + GlassMotion.duration - Date.timeIntervalSinceReferenceDate
            if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            if !Task.isCancelled { isPouring = false }
        }
        .onChange(of: level) { _, new in
            let now = Date.timeIntervalSinceReferenceDate
            motion = GlassMotion(from: motion?.state(at: now) ?? GlassState(level: new), to: new, start: now)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The glass at one moment.
nonisolated struct GlassState: Sendable {
    /// How full, 0…1.
    var level: Double
    /// 0 at rest, 1 while beer is pouring in: the head stands higher.
    var pour = 0.0
    /// Extra time for the bubbles. Every pour adds some, so they rise faster while it lasts.
    var fizz = 0.0
}

/// One change of level as a function of time, so the pour runs the same however the view updates.
///
/// Upwards it is a pour: the beer rises in 1.5 s (quick at first, slowing into the level), the head builds up in
/// the first 0.35 s, stays up while the beer rises and settles over 2.4 s from second 1 on. Downwards (Back) the
/// beer sinks in 0.7 s and the head calms down with it.
nonisolated struct GlassMotion: Sendable {
    var from: GlassState
    var to: Double
    /// `Date.timeIntervalSinceReferenceDate` when the change begins.
    var start: Double

    private static let rise = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.3, y: 0.05), endControlPoint: UnitPoint(x: 0.2, y: 1)
    )
    private static let riseDuration = 1.5
    private static let buildUp = 0.35
    private static let settleStart = 1.0
    private static let settleDuration = 2.4
    private static let sinkDuration = 0.7
    private static let fizzPerPour = 2.2

    /// How long a change of level moves: the head has settled 3.4 s after a pour began.
    static let duration = settleStart + settleDuration

    func state(at time: Double) -> GlassState {
        let elapsed = time - start
        guard elapsed > 0 else { return from }
        guard to > from.level else {
            let progress = UnitCurve.easeInOut.value(at: min(elapsed / Self.sinkDuration, 1))
            return GlassState(
                level: from.level + (to - from.level) * progress, pour: from.pour * (1 - progress), fizz: from.fizz
            )
        }
        let progress = Self.rise.value(at: min(elapsed / Self.riseDuration, 1))
        let pour: Double
        if elapsed < Self.buildUp {
            pour = from.pour + (1 - from.pour) * UnitCurve.easeOut.value(at: elapsed / Self.buildUp)
        } else if elapsed < Self.settleStart {
            pour = 1
        } else {
            pour = 1 - UnitCurve.easeInOut.value(at: min((elapsed - Self.settleStart) / Self.settleDuration, 1))
        }
        return GlassState(
            level: from.level + (to - from.level) * progress,
            pour: pour,
            fizz: from.fizz + Self.fizzPerPour * progress
        )
    }
}

/// The glass drawn for one state: the beer and its head, and the bubbles on top.
private struct BeerGlass: View {
    let state: GlassState
    let time: Double
    /// False for the still frame shown with Reduce Motion.
    var moves = true

    var body: some View {
        let glass = GlassDrawing(level: state.level, pour: state.pour, time: time, moves: moves)
        ZStack {
            Canvas { context, size in
                glass.draw(in: &context, size: size, picture: BeerPicture.shared)
            }
            // Rendered off screen in one pass and composited as one layer, which costs the main thread the least.
            .drawingGroup()
            // The bubbles belong to the beer: they sink and rise with the picture.
            BubbleLayer(time: time + state.fizz)
                .visualEffect { content, proxy in
                    content.offset(y: glass.drop * proxy.size.height)
                }
        }
    }
}

/// The bubbles at `time`: the back layer blurred and at 55 %, the chains, free bubbles and pops in front. The blur
/// and opacity are applied when compositing, not redrawn into the canvas every frame.
private struct BubbleLayer: View {
    let time: Double

    var body: some View {
        ZStack {
            Canvas { context, size in
                BubbleField.design.drawBack(in: &context, size: size, time: time)
            }
            .blur(radius: 0.9)
            .opacity(0.55)
            Canvas { context, size in
                BubbleField.design.drawFront(in: &context, size: size, time: time)
            }
        }
    }
}

// MARK: - Window visibility

/// Reports whether the window holding this view is visible on screen (not covered, minimized or on another Space),
/// so the bubbles stop drawing when nobody can see them.
private struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: VisibilityView, context: Context) {
        nsView.onChange = onChange
    }

    final class VisibilityView: NSView {
        var onChange: ((Bool) -> Void)?
        private var lastReported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(occlusionChanged(_:)),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window
                )
            }
            // Not during the current layout pass: the callback changes SwiftUI state.
            Task { @MainActor [weak self] in self?.report() }
        }

        @objc private func occlusionChanged(_ notification: Notification) {
            report()
        }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            guard visible != lastReported else { return }
            lastReported = visible
            onChange?(visible)
        }
    }
}
