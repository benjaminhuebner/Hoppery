//
//  Motion.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.07.26.
//

import AppKit
import SwiftUI

extension Theme {
    /// Motion tokens. UI springs have no visible overshoot; only the liquid settles gently.
    ///
    /// With Reduce Motion on, movement becomes a short crossfade (never nothing): use `brewAnimation(_:value:)`,
    /// `withBrewAnimation(_:_:)` or `Theme.Motion.resolve(_:reduceMotion:)`. Page content does not animate in on
    /// navigation; images and late data crossfade into reserved space.
    public enum Motion {
        /// Quick UI feedback and selection slides (spring 0.25 s, no bounce).
        public static let snappy: Animation = .spring(duration: 0.25, bounce: 0)
        /// State changes and morphs (spring 0.35 s, no bounce).
        public static let smooth: Animation = .smooth(duration: 0.35)
        /// Hover feedback: highlights and controls that appear or change on hover (spring 0.2 s, no bounce).
        public static let hover: Animation = .spring(duration: 0.2, bounce: 0)
        /// Pointer down on a button (0.12 s).
        public static let press: Animation = .spring(duration: 0.12, bounce: 0)
        /// Pointer up on a button (0.25 s).
        public static let release: Animation = .spring(duration: 0.25, bounce: 0)
        /// Content arriving (images, icons, late data): 0.2 s ease-out crossfade.
        public static let fade: Animation = .easeOut(duration: 0.2)
        /// Carousel paging (slide + crossfade): spring 0.45 s, no bounce.
        public static let page: Animation = .spring(duration: 0.45, bounce: 0)
        /// The install liquid rising: its own spring with a gentle settle. Springs retarget on every progress
        /// tick and keep their velocity, so throttled updates still look continuous.
        public static let liquid: Animation = .spring(duration: 0.7, bounce: 0.12)
        /// Liquid draining after a cancel or failure: 0.4 s, accelerating like a pour.
        public static let drain: Animation = .timingCurve(0.45, 0, 0.75, 1, duration: 0.4)
        /// What every movement becomes with Reduce Motion: a 0.2 s crossfade.
        public static let crossfade: Animation = .easeInOut(duration: 0.2)
        /// How long something may load before its arrival is shown as a change. What arrives sooner (an icon from
        /// the disk cache, release notes already fetched) is simply there: no placeholder before it and no fade.
        public static let quickArrival: Duration = .milliseconds(250)

        /// `animation`, or a short crossfade when Reduce Motion is on. Never nil: the change still animates.
        public static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? crossfade : animation
        }

        /// Whether Reduce Motion is on, for code outside a view (views read `\.accessibilityReduceMotion`).
        static var isReduced: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }
}

// MARK: - Reduce-motion aware helpers

extension View {
    /// Like `.animation(_:value:)`, but a crossfade instead of movement when Reduce Motion is on.
    public func brewAnimation<V: Equatable>(_ animation: Animation = Theme.Motion.smooth, value: V) -> some View {
        modifier(BrewAnimationModifier(animation: animation, value: value))
    }

    /// The fade for something that loads after its view appeared, when `value` changes: not animated while the
    /// view has been on screen for less than `Theme.Motion.quickArrival`, the 0.2 s crossfade after that.
    public func arrivalAnimation<V: Equatable>(value: V) -> some View {
        modifier(ArrivalAnimationModifier(value: value))
    }
}

private struct ArrivalAnimationModifier<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = ContinuousClock.now

    func body(content: Content) -> some View {
        let isQuick = ContinuousClock.now - appeared < Theme.Motion.quickArrival
        content.animation(isQuick ? nil : Theme.Motion.resolve(Theme.Motion.fade, reduceMotion: reduceMotion), value: value)
    }
}

private struct BrewAnimationModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Theme.Motion.resolve(animation, reduceMotion: reduceMotion), value: value)
    }
}

/// Applies what finished loading: at once when the wait since `start` was short (`Theme.Motion.quickArrival`), with
/// the fade when it was long enough to have been seen.
///
/// ```swift
/// let start = ContinuousClock.now
/// let image = await load()
/// withArrival(since: start) { loaded = image }
/// ```
public func withArrival(since start: ContinuousClock.Instant, _ body: () -> Void) {
    if ContinuousClock.now - start < Theme.Motion.quickArrival {
        body()
    } else {
        withBrewAnimation(Theme.Motion.fade, body)
    }
}

/// `withAnimation` that respects Reduce Motion: the state change still animates, as a crossfade.
@discardableResult
public func withBrewAnimation<Result>(
    _ animation: Animation = Theme.Motion.smooth,
    _ body: () throws -> Result
) rethrows -> Result {
    try withAnimation(Theme.Motion.resolve(animation, reduceMotion: Theme.Motion.isReduced), body)
}
