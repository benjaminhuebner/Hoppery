//
//  TitleBarClick.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.11.26.
//

import AppKit
import SwiftUI

extension View {
    /// Makes a round control clickable under the title bar, which covers the top ~32 pt of content (even with the
    /// toolbar hidden) and takes clicks there as window drags. A local event monitor catches the click on the circle
    /// first and runs `action`; give the control's own action the same closure for keyboard and accessibility.
    public func clickableUnderTitleBar(_ action: @escaping () -> Void) -> some View {
        background { TitleBarClick(action: action) }
    }
}

private struct TitleBarClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ClickView {
        let view = ClickView()
        view.action = action
        return view
    }

    func updateNSView(_ view: ClickView, context: Context) {
        view.action = action
    }

    static func dismantleNSView(_ view: ClickView, coordinator: ()) {
        view.removeMonitor()
    }

    /// As large as the control it stands behind; it never takes a click itself.
    final class ClickView: NSView {
        var action: () -> Void = {}
        private var monitor: Any?
        // A mouse-down on the control was taken; its mouse-up decides.
        private var isTracking = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            isTracking = false
        }

        private func handle(_ event: NSEvent) -> Bool {
            // Only this window's clicks, and not while a sheet has them.
            guard let window, event.window === window, window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor else {
                isTracking = false
                return false
            }
            let isInside = contains(event.locationInWindow)
            switch event.type {
            case .leftMouseDown:
                // A new press always starts over: a mouse-up that never arrived (the pointer left the window) must
                // not make the next click's mouse-up disappear.
                isTracking = isInside
                return isInside
            case .leftMouseUp:
                guard isTracking else { return false }
                isTracking = false
                if isInside { action() }
                return true
            default:
                return false
            }
        }

        private func contains(_ windowPoint: NSPoint) -> Bool {
            let point = convert(windowPoint, from: nil)
            let radius = min(bounds.width, bounds.height) / 2
            guard radius > 0 else { return false }
            return hypot(point.x - bounds.midX, point.y - bounds.midY) <= radius
        }
    }
}
