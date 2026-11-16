//
//  DebugScroll.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.11.26.
//

#if DEBUG
import AppKit

/// A scroll gesture into this instance's own main window without a trackpad: the events of two fingers that go
/// down, move and lift, each handed to the view AppKit's hit test finds under the point (as `NSWindow.sendEvent`
/// does). Unlike `-autoScroll`, which moves the clip view directly, these events have scroll phases, so SwiftUI's
/// choice of the scroll view under the pointer, its `interacting` phase and paging react as to a real gesture.
///
/// A scroll event can only be made from a CoreGraphics event, which has no window or location in it: AppKit takes
/// both from the window server. The window is set through field 51 of the CoreGraphics event, where AppKit reads it;
/// for the location, the event's class is swapped for `LocatedScrollEvent`. Such an event doesn't come out of the
/// app's event queue again, so it is handed to the view directly.
///
/// Post the distributed notification `com.benjaminhuebner.Hoppery.debugScroll` with "x,y,dx,dy[,seconds]" as its
/// object. `x,y` is the pointer's position in window points from the top left (as for `DebugClick`); `dx,dy` is how
/// far the content moves under the fingers (negative `dy`: towards the end of the page; negative `dx`: the next hero
/// card) in `seconds` (0.2 by default). There is no glide after the fingers lift: a scroll view ignores momentum
/// events handed to it directly, so SwiftUI's `decelerating` phase can't be shown this way.
enum DebugScroll {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.benjaminhuebner.Hoppery.debugScroll"), object: nil, queue: .main
        ) { notification in
            let parts = (notification.object as? String ?? "").split(separator: ",").compactMap { Double($0) }
            guard parts.count == 4 || parts.count == 5 else { return }
            let seconds = parts.count == 5 ? min(max(parts[4], 0.05), 20) : 0.2
            MainActor.assumeIsolated {
                gesture(at: CGPoint(x: parts[0], y: parts[1]), by: CGVector(dx: parts[2], dy: parts[3]), seconds: seconds)
            }
        }
    }

    // CoreGraphics' values for a scroll event's phases (CGEventTypes.h).
    private enum Phase { static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4 }

    static func gesture(at point: CGPoint, by distance: CGVector, seconds: Double) {
        guard let window = NSApp.debugTargetWindows.first, let primary = NSScreen.screens.first else { return }
        // Where the pointer would be, in CoreGraphics' screen coordinates (from the top left of the first screen).
        let location = CGPoint(x: window.frame.minX + point.x, y: primary.frame.maxY - (window.frame.maxY - point.y))
        NSLog("Hoppery debugScroll at %.0f,%.0f by %.0f,%.0f in %.2f s", point.x, point.y, distance.dx, distance.dy, seconds)

        // Whole pixels per event; what is left over goes into the next one, so a slow gesture moves too.
        var carry = CGVector.zero
        func send(_ delta: CGVector, phase: Int64) {
            let wanted = CGVector(dx: delta.dx + carry.dx, dy: delta.dy + carry.dy)
            let whole = CGVector(dx: wanted.dx.rounded(.towardZero), dy: wanted.dy.rounded(.towardZero))
            carry = CGVector(dx: wanted.dx - whole.dx, dy: wanted.dy - whole.dy)
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                      wheel1: Int32(whole.dy), wheel2: Int32(whole.dx), wheel3: 0)
            else { return }
            event.location = location
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            if let windowField = CGEventField(rawValue: 51) {
                event.setIntegerValueField(windowField, value: Int64(window.windowNumber))
            }
            guard let converted = NSEvent(cgEvent: event),
                  let frameView = window.contentView?.superview ?? window.contentView else { return }
            let inWindow = NSPoint(x: point.x, y: window.frame.height - point.y)
            LocatedScrollEvent.place = inWindow
            object_setClass(converted, LocatedScrollEvent.self)
            // The view under the point, found anew for every event, as `NSWindow.sendEvent` finds it.
            let view = frameView.hitTest(frameView.superview?.convert(inWindow, from: nil) ?? inWindow) ?? window.contentView
            view?.scrollWheel(with: converted)
        }

        // One event per 8 ms.
        let steps = max(Int((seconds / 0.008).rounded()), 1)
        // The first event already moves, as a trackpad's does: that tells nested scroll views which one the
        // gesture is for.
        var schedule: [(CGVector, Int64)] = []
        for index in 0..<steps {
            schedule.append((CGVector(dx: distance.dx / Double(steps), dy: distance.dy / Double(steps)),
                             index == 0 ? Phase.began : Phase.changed))
        }
        schedule.append((.zero, Phase.ended))
        let start = DispatchTime.now()
        for (index, entry) in schedule.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: start + .milliseconds(8 * index)) {
                MainActor.assumeIsolated { send(entry.0, phase: entry.1) }
            }
        }
    }
}

/// A scroll event that says where in its window it is (`DebugScroll`): one gesture at a time, so one place.
nonisolated private final class LocatedScrollEvent: NSEvent {
    nonisolated(unsafe) static var place = NSPoint.zero

    override var locationInWindow: NSPoint { Self.place }
}
#endif
