//
//  DebugAutoScroll.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.11.26.
//

#if DEBUG
import AppKit
import BrewDesign
import os

/// `-autoScroll YES`, for profiling: after `-scrollDelay` seconds (4 by default) the page in the main window scrolls
/// down and up at about 840 pt/s for 20 seconds. With `-autoScrollGesture YES` it does so by scroll gestures
/// (`runGestures`).
///
/// It moves the page's own `NSScrollView` the way a trackpad does (`NSClipView.scroll(to:)` plus
/// `reflectScrolledClipView`), with no SwiftUI state changes per frame and no posted events. The scroll view is the
/// largest one in the largest visible window, looked up again when the page changes; a page shorter than the window
/// isn't moved.
///
/// The run is an `os_signpost` interval ("Auto Scroll", category "Performance") and holds a latency-critical
/// `ProcessInfo` activity. `-autoScrollSnapshot /private/tmp/name.png` also writes a `DebugSnapshot` before the first
/// movement (`name-top.png`) and at the end of the page (`name-bottom.png`), pausing 0.6 s for each.
enum DebugAutoScroll {
    /// Points per second, about a brisk two-finger swipe.
    private static let speed: CGFloat = 840
    private static let duration: Duration = .seconds(20)

    private static var didStart = false
    private static let signposter = OSSignposter(subsystem: "com.benjaminhuebner.Hoppery", category: "Performance")

    static func startIfRequested() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "autoScroll"), !didStart else { return }
        didStart = true
        let delay = max(LaunchOptions.scrollDelay, 0)
        let snapshot = defaults.string(forKey: "autoScrollSnapshot")
            .flatMap { $0.hasPrefix("/private/tmp/") && $0.hasSuffix(".png") ? $0 : nil }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            await run(snapshot: snapshot)
        }
    }

    private static func run(snapshot: String?) async {
        let clock = ContinuousClock()
        // One step per display frame (120 Hz on ProMotion); the distance follows the time that really passed.
        let framesPerSecond = max(NSScreen.main?.maximumFramesPerSecond ?? 60, 30)
        let frame = Duration.seconds(1) / framesPerSecond
        if let snapshot { await takeSnapshot(snapshot, suffix: "top") }
        var tookBottomSnapshot = snapshot == nil
        var scrollView: NSScrollView?
        // Distance from the top of the page, so a flipped and an unflipped document move the same way.
        var travelled: CGFloat = 0
        var direction: CGFloat = 1
        let state = signposter.beginInterval("Auto Scroll")
        // A profiling run usually sits behind other windows, where App Nap would coalesce its timers.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical], reason: "Auto Scroll")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            signposter.endInterval("Auto Scroll", state)
        }
        let end = clock.now + duration
        if UserDefaults.standard.bool(forKey: "autoScrollGesture") {
            await runGestures(until: end)
            return
        }
        // The page moves without a scroll phase, so this says it scrolls, as a swipe would (`ScrollActivity`).
        ScrollActivity.shared.isScrolling = true
        defer { ScrollActivity.shared.isScrolling = false }
        var last = clock.now
        while clock.now < end {
            try? await Task.sleep(for: frame)
            let now = clock.now
            let elapsed = CGFloat((now - last) / .seconds(1))
            last = now
            // Found again after a navigation; it carries on from wherever that page is.
            var isNew = false
            if scrollView?.window == nil { scrollView = pageScrollView(); isNew = true }
            guard let scrollView else { continue }
            let clip = scrollView.contentView
            let range = scrollRange(of: clip)
            let length = range.upperBound - range.lowerBound
            guard length > 1 else { continue }
            let flipped = scrollView.documentView?.isFlipped ?? true
            if isNew {
                travelled = flipped ? clip.bounds.origin.y - range.lowerBound : range.upperBound - clip.bounds.origin.y
                direction = 1
            }
            travelled = min(max(travelled + direction * speed * min(elapsed, 0.1), 0), length)
            if travelled >= length { direction = -1 } else if travelled <= 0 { direction = 1 }
            let y = flipped ? range.lowerBound + travelled : range.upperBound - travelled
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            scrollView.reflectScrolledClipView(clip)
            if !tookBottomSnapshot, travelled >= length, let snapshot {
                tookBottomSnapshot = true
                await takeSnapshot(snapshot, suffix: "bottom")
                last = clock.now
            }
        }
    }

    /// `-autoScrollGesture YES`: the same way down and up by scroll gestures (`DebugScroll`), so the page scrolls as
    /// under a hand: the scroll view takes the events, SwiftUI reports its phases and the display paces the frames.
    /// Moving the clip view from a sleeping task makes the next step late after every slow frame, which the Hitches
    /// instrument counts as hitches of its own.
    private static func runGestures(until end: ContinuousClock.Instant) async {
        let clock = ContinuousClock()
        var direction: CGFloat = 1
        while clock.now < end {
            guard let scrollView = pageScrollView(), let window = scrollView.window else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            let clip = scrollView.contentView
            let range = scrollRange(of: clip)
            let length = range.upperBound - range.lowerBound
            guard length > 1 else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            let flipped = scrollView.documentView?.isFlipped ?? true
            let travelled = flipped ? clip.bounds.origin.y - range.lowerBound : range.upperBound - clip.bounds.origin.y
            if travelled >= length - 1 { direction = -1 } else if travelled <= 1 { direction = 1 }
            // A gesture can end a few points short of an end (whole pixels per event, rubber banding); with that
            // little room left, turn round instead of waiting there.
            if (direction > 0 ? length - travelled : travelled) < speed * 0.05 { direction = -direction }
            let room = direction > 0 ? length - travelled : travelled
            let remaining = (end - clock.now) / .seconds(1)
            guard remaining > 0.05 else { break }
            let seconds = min(Double(room / speed), remaining)
            guard seconds > 0.05 else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            // The middle of the page, in window points from the top left.
            let frame = scrollView.convert(scrollView.bounds, to: nil)
            let point = CGPoint(x: frame.midX, y: window.frame.height - frame.midY)
            DebugScroll.gesture(at: point, by: CGVector(dx: 0, dy: -direction * speed * seconds), seconds: seconds)
            try? await Task.sleep(for: .seconds(seconds + 0.15))
        }
    }

    /// The largest scroll view of the largest visible window: the page.
    private static func pageScrollView() -> NSScrollView? {
        let window = NSApp.windows
            .filter { $0.isVisible && !($0 is NSPanel) }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        guard let root = window?.contentView else { return nil }
        var best: NSScrollView?
        var bestArea: CGFloat = 0
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            if let scrollView = view as? NSScrollView, scrollView.documentView != nil {
                let area = scrollView.frame.width * scrollView.frame.height
                if area > bestArea { best = scrollView; bestArea = area }
            }
            stack.append(contentsOf: view.subviews)
        }
        return best
    }

    /// The clip view's lowest and highest vertical origin, content insets included.
    private static func scrollRange(of clip: NSClipView) -> ClosedRange<CGFloat> {
        var probe = clip.bounds
        probe.origin.y = -1_000_000
        let low = clip.constrainBoundsRect(probe).origin.y
        probe.origin.y = 1_000_000
        let high = clip.constrainBoundsRect(probe).origin.y
        return min(low, high)...max(low, high)
    }

    /// Asks `DebugSnapshot` (installed with the launch actions) for a picture and gives it time to be written.
    private static func takeSnapshot(_ path: String, suffix: String) async {
        let file = path.replacingOccurrences(of: ".png", with: "-\(suffix).png")
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.benjaminhuebner.Hoppery.debugSnapshot"), object: file, userInfo: nil,
            deliverImmediately: true)
        try? await Task.sleep(for: .milliseconds(600))
    }
}

/// `-debugLightRows 10`: for that many seconds after launch, pages count as scrolling although they stand still, so
/// rows created meanwhile draw their Get pills as pictures of the buttons (`PillStandIn`); then the pages rest and
/// the pills become buttons. Both states must look the same, and a click on a picture must work like the button.
enum DebugLightRows {
    static func startIfRequested() {
        let seconds = UserDefaults.standard.double(forKey: "debugLightRows")
        guard seconds > 0 else { return }
        ScrollActivity.shared.hold(true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(min(seconds, 120)))
            ScrollActivity.shared.hold(false)
        }
    }
}
#endif
