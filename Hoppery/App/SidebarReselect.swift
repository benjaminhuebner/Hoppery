//
//  SidebarReselect.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.11.26.
//

import AppKit
import SwiftUI

/// Tells when the sidebar row that is already selected is clicked again: `List(selection:)` reports a click only when
/// it changes the selection, so a click on the selected row wouldn't lead back to the destination's start page.
///
/// A local event monitor sees the mouse go down, checks whether that is on the selected row of the sidebar's list and,
/// if so, calls `action` after the list handled the click. It changes no event and ignores clicks elsewhere, with
/// Control held (the context menu) or on another row. It acts on mouse-down because the list's own tracking takes the
/// mouse-up, which never reaches a monitor. If the list isn't found, nothing happens.
struct SidebarReselect: NSViewRepresentable {
    /// Called on the main actor after a click on the selected row.
    let action: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.action = action
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.action = action
    }

    final class MonitorView: NSView {
        var action: (() -> Void)?
        private var monitor: Any?
        private weak var table: NSTableView?

        override var intrinsicContentSize: NSSize { .zero }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                stop()
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                    MainActor.assumeIsolated { self?.observe(event) }
                    return event
                }
            }
        }

        isolated deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func observe(_ event: NSEvent) {
            guard let window, event.window === window, !event.modifierFlags.contains(.control),
                  let table = sidebarTable(),
                  // What the click really reaches: not a row under the bar at the sidebar's foot.
                  let hit = window.contentView?.hitTest(event.locationInWindow),
                  hit === table || hit.isDescendant(of: table) else { return }
            let row = table.row(at: table.convert(event.locationInWindow, from: nil))
            guard row >= 0, table.selectedRowIndexes.contains(row) else { return }
            // After the list handled the click itself.
            DispatchQueue.main.async { [weak self] in self?.action?() }
        }

        /// The sidebar's list: the first table view under the nearest ancestor that has one (this view sits in the
        /// list's background). The search stops at the split view, so it never takes a table of the page beside it.
        private func sidebarTable() -> NSTableView? {
            if let table, table.window != nil { return table }
            var ancestor = superview
            while let current = ancestor, !(current is NSSplitView) {
                if let found = Self.firstTable(in: current) {
                    table = found
                    return found
                }
                ancestor = current.superview
            }
            return nil
        }

        private static func firstTable(in root: NSView) -> NSTableView? {
            var stack = [root]
            while let view = stack.popLast() {
                if let table = view as? NSTableView { return table }
                stack.append(contentsOf: view.subviews)
            }
            return nil
        }
    }
}
