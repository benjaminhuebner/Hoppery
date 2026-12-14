//
//  PageSwipeTracking.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.12.26.
//

import AppKit
import SwiftUI

extension View {
    /// On a horizontal scroll view's content: a sideways trackpad swipe pages the row as AppKit pages
    /// (`NSEvent.trackSwipeEvent`): it follows the fingers, and when they lift macOS decides whether it pages.
    /// `pitch` is one page's distance, `onSwipe` tells when a swipe starts and ends, then `onPage` gives the pages
    /// moved (minus one, zero or one). Without "Swipe between pages" the scroll view scrolls as before.
    public func pageSwipeTracking(
        pitch: @escaping () -> CGFloat, onSwipe: @escaping (Bool) -> Void, onPage: @escaping (Int) -> Void
    ) -> some View {
        background(PageSwipeTracker(pitch: pitch, onSwipe: onSwipe, onPage: onPage))
    }
}

private struct PageSwipeTracker: NSViewRepresentable {
    let pitch: () -> CGFloat
    let onSwipe: (Bool) -> Void
    let onPage: (Int) -> Void

    func makeNSView(context: Context) -> PageSwipeTrackerView {
        let view = PageSwipeTrackerView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: PageSwipeTrackerView, context: Context) {
        view.pitch = pitch
        view.onSwipe = onSwipe
        view.onPage = onPage
    }

    static func dismantleNSView(_ view: PageSwipeTrackerView, coordinator: ()) {
        view.stopWatching()
    }
}

/// Lies in the scroll view's content, so `enclosingScrollView` is the row it pages; it takes no clicks.
final class PageSwipeTrackerView: NSView {
    var pitch: () -> CGFloat = { 0 }
    var onSwipe: (Bool) -> Void = { _ in }
    var onPage: (Int) -> Void = { _ in }
    private var monitor: Any?
    /// From the first swipe until the row rests on a page again, through swipes that take over a turning one.
    private var isTracking = false
    /// Counts the swipes; a handler gives up once another swipe took over.
    private var swipeCount = 0
    /// Where the first of those swipes began. The pages lie whole pitches from it.
    private var origin: CGFloat = 0
    /// The row's last place and which way it last moved, so a swipe that takes over knows where it was going.
    private var lastX: CGFloat = 0
    private var heading: CGFloat = 0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopWatching() } else { startWatching() }
    }

    func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func startWatching() {
        guard monitor == nil else { return }
        // A monitor sees the swipe's first event before the scroll view starts scrolling with it.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.trackSwipe(from: event) else { return event }
            return nil
        }
    }

    /// Starts following a swipe that begins sideways over the row; false leaves the event to the scroll view.
    private func trackSwipe(from event: NSEvent) -> Bool {
        guard event.phase == .began, let window, event.window === window,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY),
              let scrollView = enclosingScrollView,
              scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil)),
              let target = window.contentView?.superview?.hitTest(event.locationInWindow),
              // The row, or the page around it with its arrows; not the sidebar laid over it, nor another page.
              target.isDescendant(of: scrollView)
                || scrollView.isDescendant(of: target) && target.enclosingScrollView === scrollView.enclosingScrollView
        else { return false }
        let pitch = pitch()
        guard pitch > 0 else { return false }
        let clip = scrollView.contentView
        let from = clip.bounds.minX
        let takesOver = isTracking
        if !takesOver {
            origin = from
            heading = 0
        }
        // A turning row counts as on the page it is heading for, so two quick swipes turn two pages.
        let page = (from - origin) / pitch
        let base = !takesOver || abs(page - page.rounded()) < 0.01 ? page.rounded()
            : heading > 0 ? page.rounded(.up) : heading < 0 ? page.rounded(.down) : page.rounded()
        let back = Self.constrained(origin + (base - 1) * pitch, in: clip)
        let stay = Self.constrained(origin + base * pitch, in: clip)
        let on = Self.constrained(origin + (base + 1) * pitch, in: clip)
        lastX = from
        isTracking = true
        swipeCount += 1
        let swipe = swipeCount
        if !takesOver { onSwipe(true) }
        // An amount of minus one brings the next page, one the page before.
        event.trackSwipeEvent(options: [.clampGestureAmount], dampenAmountThresholdMin: on > from + 0.5 ? -1 : 0,
                              max: back < from - 0.5 ? 1 : 0) { [weak self] amount, _, isComplete, stop in
            guard let self, self.isTracking, self.swipeCount == swipe else {
                stop.pointee = true
                return
            }
            // At an end the amount is damped, which gives a little and springs back.
            let x = amount < 0 ? from - amount * (on > from ? on - from : pitch)
                : from - amount * (back < from ? from - back : pitch)
            if x != self.lastX {
                self.heading = x - self.lastX
                self.lastX = x
            }
            clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
            scrollView.reflectScrolledClipView(clip)
            guard isComplete else { return }
            self.finish(at: x, resting: amount < -0.5 ? on : amount > 0.5 ? back : stay, in: clip, pitch: pitch,
                        swipe: swipe)
        }
        return true
    }

    /// Settles the row on `rest`, gliding there when a reversed swipe that took over leaves it short.
    private func finish(at x: CGFloat, resting rest: CGFloat, in clip: NSClipView, pitch: CGFloat, swipe: Int) {
        let pages = ((rest - origin) / pitch).rounded()
        let end = { [weak self] in
            guard let self, self.swipeCount == swipe else { return }
            self.isTracking = false
            self.onSwipe(false)
            self.onPage(Int(pages))
        }
        guard abs(rest - x) >= 0.5 else { return end() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clip.animator().setBoundsOrigin(NSPoint(x: rest, y: clip.bounds.minY))
        } completionHandler: { MainActor.assumeIsolated(end) }
    }

    /// `x` within the row's own limits.
    private static func constrained(_ x: CGFloat, in clip: NSClipView) -> CGFloat {
        clip.constrainBoundsRect(NSRect(origin: NSPoint(x: x, y: clip.bounds.minY), size: clip.bounds.size)).minX
    }
}
