//
//  SearchFocusRelease.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.11.26.
//

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Ends typing in a search field on a click elsewhere (AppKit keeps the field focused when the click lands on
/// something that can't take focus), and in the sidebar's empty field on Esc. The local event monitor passes every
/// other event on and goes with the view.
struct SearchFocusRelease: NSViewRepresentable {
    /// The sidebar's search is active (`searchable`'s `isPresented`). SwiftUI doesn't see a field let go here: while
    /// this stays true, it puts the cursor back into the field at the next change of the query.
    @Binding var isSearchPresented: Bool
    /// The sidebar's width: the center of its search field lies within it from the window's leading edge, a page's
    /// filter field's beyond it.
    var sidebarWidth: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(for: view)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isSearchPresented = $isSearchPresented
        context.coordinator.sidebarWidth = sidebarWidth
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Ends typing in the store window's search field (the query and its results stay), for a page that opened
    /// without a click (Return, an accessibility press). The caller ends the sidebar's search presentation too.
    static func release() {
        for window in NSApp.windows where window.identifier?.rawValue.hasPrefix(AppWindow.main) == true {
            guard editedSearchField(in: window) != nil else { continue }
            window.makeFirstResponder(nil)
        }
    }

    /// Takes keyboard focus off a control of the page being left (Tab put it there): SwiftUI would hand it to the
    /// sidebar's search field once that page is hidden. Text fields keep theirs; the sidebar's list never has it.
    static func releasePageFocus() {
        for window in NSApp.windows where window.identifier?.rawValue.hasPrefix(AppWindow.main) == true {
            guard window.firstResponder is NSView, !(window.firstResponder is NSTextView) else { continue }
            window.makeFirstResponder(nil)
        }
    }

    /// The search field being typed in, if any: the sidebar's, or a page's filter field (both `NSSearchField`).
    /// Other text fields, such as the console's prompt, keep their focus.
    static func editedSearchField(in window: NSWindow) -> NSSearchField? {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor.delegate as? NSSearchField
    }

    @MainActor
    final class Coordinator {
        private var monitor: Any?
        private var endEditingObserver: (any NSObjectProtocol)?
        private weak var anchor: NSView?
        var isSearchPresented: Binding<Bool>?
        var sidebarWidth: CGFloat = 0

        func install(for view: NSView) {
            anchor = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
            endEditingObserver = NotificationCenter.default.addObserver(
                forName: NSControl.textDidEndEditingNotification, object: nil, queue: .main
            ) { [weak self] notification in
                guard notification.object is NSSearchField else { return }
                MainActor.assumeIsolated { self?.searchFieldEditingEnded() }
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let endEditingObserver { NotificationCenter.default.removeObserver(endEditingObserver) }
            monitor = nil
            endEditingObserver = nil
        }

        /// The sidebar's field may have given up the cursor another way (Tab). Checked a moment later: Return ends
        /// editing too, but the field keeps the cursor.
        private func searchFieldEditingEnded() {
            guard isSearchPresented?.wrappedValue == true else { return }
            Task { @MainActor [weak self] in
                guard let self, let window = self.anchor?.window else { return }
                if let edited = SearchFocusRelease.editedSearchField(in: window), self.isSidebarField(edited) { return }
                if self.isSearchPresented?.wrappedValue == true { self.isSearchPresented?.wrappedValue = false }
            }
        }

        /// The sidebar's field rather than a page's filter field.
        private func isSidebarField(_ field: NSSearchField) -> Bool {
            field.convert(field.bounds, to: nil).midX < sidebarWidth
        }

        /// Only in this view's window and only while a search field is being typed in: a click outside it, or Esc in
        /// the sidebar's field with nothing typed (with a query the field clears it itself). Only that Esc is taken.
        private func handle(_ event: NSEvent) -> Bool {
            guard let window = anchor?.window, event.window === window,
                  let field = SearchFocusRelease.editedSearchField(in: window) else { return false }
            switch event.type {
            case .leftMouseDown where !field.convert(field.bounds, to: nil).contains(event.locationInWindow):
                release(in: window)
                return false
            case .keyDown where event.keyCode == UInt16(kVK_Escape) && field.stringValue.isEmpty
                && isSidebarField(field):
                release(in: window)
                return true
            default:
                return false
            }
        }

        private func release(in window: NSWindow) {
            window.makeFirstResponder(nil)
            if isSearchPresented?.wrappedValue == true { isSearchPresented?.wrappedValue = false }
        }
    }
}

/// Back with the mouse's back button (button 3) or a two-finger swipe to the right, Forward with button 4 or a swipe to
/// the left. A local monitor handles only this view's window's events and passes every other event on.
struct BackGestures: NSViewRepresentable {
    let goBack: @MainActor () -> Void
    let goForward: @MainActor () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.goBack = goBack
        context.coordinator.goForward = goForward
        context.coordinator.install(for: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.goBack = goBack
        context.coordinator.goForward = goForward
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        private var monitor: Any?
        private weak var anchor: NSView?
        var goBack: @MainActor () -> Void = {}
        var goForward: @MainActor () -> Void = {}

        func install(for view: NSView) {
            anchor = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .swipe]) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window = anchor?.window, event.window === window else { return false }
            switch event.type {
            case .otherMouseDown where event.buttonNumber == 3:
                goBack()
                return true
            case .otherMouseDown where event.buttonNumber == 4:
                goForward()
                return true
            case .swipe where event.deltaX > 0:
                goBack()
                return true
            case .swipe where event.deltaX < 0:
                goForward()
                return true
            default:
                return false
            }
        }
    }
}
