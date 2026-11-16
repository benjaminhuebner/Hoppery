//
//  SearchFocusRelease.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.11.26.
//

import AppKit
import SwiftUI

/// A click anywhere outside the toolbar's search field ends typing in it. AppKit keeps a field focused when the click
/// lands on something that can't take focus (the page, a picture, the sidebar's background), so this watches the
/// window's clicks and gives up the field editor; the query and its results stay.
///
/// A local event monitor only sees this app's events, returns every event unchanged and is removed with the view.
struct SearchFocusRelease: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(for: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// The search field being typed in, if any: the toolbar's, or a page's filter field (both `NSSearchField`).
    /// Other text fields, such as the console's prompt, keep their focus.
    static func editedSearchField(in window: NSWindow) -> NSSearchField? {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor.delegate as? NSSearchField
    }

    @MainActor
    final class Coordinator {
        private var monitor: Any?
        private weak var anchor: NSView?

        func install(for view: NSView) {
            anchor = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.releaseSearchFocus(for: event) }
                return event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// Only in this view's window, only while a search field is being typed in, only for a click outside it.
        private func releaseSearchFocus(for event: NSEvent) {
            guard let window = anchor?.window, event.window === window,
                  let field = SearchFocusRelease.editedSearchField(in: window) else { return }
            let frame = field.convert(field.bounds, to: nil)
            guard !frame.contains(event.locationInWindow) else { return }
            window.makeFirstResponder(nil)
        }
    }
}
