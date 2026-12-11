//
//  SidebarWidthPin.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.11.26.
//

import AppKit
import OSLog
import SwiftUI

/// Pins the main window's sidebar to `width`: SwiftUI's `NSSplitViewController` lays it out at 230 pt and autosaves
/// that, whatever `navigationSplitViewColumnWidth` says (macOS 26 may give it a few points more, which counts as
/// pinned). It also keeps the sidebar list from taking keyboard focus (neutral selection), undoes the launch focus of
/// the search field (`LaunchSearchFocus`) and reports the sidebar's real width.
struct SidebarWidthPin: NSViewRepresentable {
    /// The on-screen sidebar width. The split item's frame and the sidebar's visible edge coincide, so this is also
    /// the item's thickness. Room for the longest category name in semibold, as a selected row shows it
    /// (« Confidentialité et sécurité », 164 pt).
    static let width: CGFloat = 232

    /// Says whether a focus of the search field is the automatic one during launch.
    let launchFocus: LaunchSearchFocus
    /// Called, after the layout pass, with the sidebar's width whenever it changes.
    var onWidthChange: (CGFloat) -> Void = { _ in }

    func makeNSView(context: Context) -> PinView {
        let view = PinView()
        view.launchFocus = launchFocus
        view.onWidthChange = onWidthChange
        return view
    }

    func updateNSView(_ nsView: PinView, context: Context) {
        nsView.launchFocus = launchFocus
        nsView.onWidthChange = onWidthChange
        // Counted against `maximumCorrections` like the split view's own resizes: on macOS 26.4.1 the sidebar never
        // takes the pinned width, and an uncounted `apply` here would move the divider on every SwiftUI update.
        nsView.apply(onlyIfDrifted: true)
    }

    final class PinView: NSView {
        private weak var splitView: NSSplitView?
        private weak var item: NSSplitViewItem?
        private var observer: NSObjectProtocol?
        private var scrollerStyleObserver: NSObjectProtocol?
        var launchFocus: LaunchSearchFocus?
        var onWidthChange: ((CGFloat) -> Void)?
        /// The width last handed to `onWidthChange`; `RootView` starts with the pinned width.
        private var reportedWidth = SidebarWidthPin.width
        private static let log = Logger(subsystem: "com.benjaminhuebner.Hoppery", category: "SidebarWidth")

        override var intrinsicContentSize: NSSize { .zero }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        isolated deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let scrollerStyleObserver { NotificationCenter.default.removeObserver(scrollerStyleObserver) }
        }

        private func attach() {
            guard splitView == nil else { return apply(onlyIfDrifted: true) }
            var view: NSView? = superview
            while let current = view, !(current is NSSplitView) { view = current.superview }
            #if DEBUG
            Self.log.notice("attach: split view \(view.map { String(describing: type(of: $0)) } ?? "none", privacy: .public), delegate \((view as? NSSplitView)?.delegate.map { String(describing: type(of: $0)) } ?? "none", privacy: .public)")
            #endif
            guard let splitView = view as? NSSplitView,
                  let controller = splitView.delegate as? NSSplitViewController,
                  let item = controller.splitViewItems.first(where: { $0.behavior == .sidebar }) ?? controller.splitViewItems.first
            else { return }
            self.splitView = splitView
            self.item = item
            splitView.autosaveName = nil
            Self.prepareList(in: splitView.arrangedSubviews.first)
            // SwiftUI focuses the sidebar's search field a moment after the window appears: during the window's
            // first second take the cursor out again, unless the user clicked or typed.
            launchFocus?.start()
            for delay in [0.1, 0.5, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, let window else { return }
                    Self.prepareList(in: self.splitView?.arrangedSubviews.first)
                    // The width again, in case the split view wasn't ready for it when this view was attached.
                    self.apply(onlyIfDrifted: true)
                    self.reportWidth()
                    if self.launchFocus?.undoesFocus == true, window.firstResponder is NSTextView {
                        window.makeFirstResponder(nil)
                    }
                }
            }
            observer = NotificationCenter.default.addObserver(
                forName: NSSplitView.didResizeSubviewsNotification, object: splitView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.apply(onlyIfDrifted: true)
                    self?.reportWidth()
                }
            }
            // A mouse plugged in: AppKit gives every scroll view the legacy scroller, this one gets the overlay back
            // after it.
            scrollerStyleObserver = NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    DispatchQueue.main.async { [weak self] in
                        Self.prepareList(in: self?.splitView?.arrangedSubviews.first)
                    }
                }
            }
            apply()
            reportWidth()
        }

        /// Hands the sidebar's width to `onWidthChange` when it changed by more than half a point. Asynchronously:
        /// it changes SwiftUI state, which must not happen inside AppKit's resize, and nothing here runs inside
        /// itself.
        private func reportWidth() {
            guard let sidebar = splitView?.arrangedSubviews.first else { return }
            let width = sidebar.frame.width
            guard width > 0, abs(width - reportedWidth) > 0.5 else { return }
            reportedWidth = width
            DispatchQueue.main.async { [weak self] in self?.onWidthChange?(width) }
        }

        /// The sidebar list never takes keyboard focus: a focused source list draws its selection in the accent color
        /// over the whole row. Clicks still select; ⌘1… and the Store menu switch pages from the keyboard.
        /// Its scroller is the overlay one: with a mouse, the legacy scroller would take 15 pt from every label of the
        /// fixed-width sidebar. (SwiftUI's `.scrollIndicators(.never)` also drops the scroll edge effect on macOS 26.)
        private static func prepareList(in sidebar: NSView?) {
            guard let sidebar else { return }
            var stack = [sidebar]
            while let view = stack.popLast() {
                if let table = view as? NSTableView {
                    if let scrollView = table.enclosingScrollView, scrollView.scrollerStyle != .overlay {
                        scrollView.scrollerStyle = .overlay
                    }
                    if !table.refusesFirstResponder {
                        table.refusesFirstResponder = true
                        if table.window?.firstResponder === table { table.window?.makeFirstResponder(nil) }
                        #if DEBUG
                        log.notice("Sidebar list \(String(describing: type(of: table)), privacy: .public): no keyboard focus")
                        #endif
                    }
                }
                stack.append(contentsOf: view.subviews)
            }
        }

        /// True while `apply` moves the divider. Moving it makes the split view post `didResizeSubviews` at once, and
        /// that notification calls `apply` again.
        private var isApplying = false
        /// How often the width was put back after the split view changed it, in all and (as times) in the last second.
        private var corrections = 0
        private var correctionTimes: [TimeInterval] = []
        /// The limits on that: this many a second, and this many for one window. Past them the split view is left
        /// alone: this system keeps another width.
        private static let correctionsPerSecond = 4
        private static let maximumCorrections = 60
        /// The width the sidebar took the last time the divider was put at the pinned width, where the system gives
        /// it more than asked (macOS 26: 8 pt more). That width counts as pinned.
        private var acceptedWidth: CGFloat?
        /// One look a moment later is waiting to run (`retrySoon`).
        private var hasPendingRetry = false

        /// Sets the thickness limits and moves the divider to the pinned width. Never reentrant and rate-limited: on
        /// macOS 26.4.1 every correction triggers another resize. On macOS 26 a correction that changed nothing at
        /// launch is retried a moment later.
        func apply(onlyIfDrifted: Bool = false) {
            guard !isApplying else { return }
            guard let splitView, let item, !item.isCollapsed, let sidebar = splitView.arrangedSubviews.first else { return }
            let target = SidebarWidthPin.width
            let current = Self.measuredWidth(of: sidebar)
            let isDrifted = Self.isOff(current, target: target, accepted: acceptedWidth)
            if onlyIfDrifted {
                guard isDrifted else { return }
                guard takeCorrection() else { return retrySoon() }
            }
            isApplying = true
            defer { isApplying = false }
            if item.minimumThickness != target { item.minimumThickness = target }
            if item.maximumThickness != target { item.maximumThickness = target }
            item.holdingPriority = NSLayoutConstraint.Priority(260)
            item.canCollapse = false
            if isDrifted {
                splitView.setPosition(target, ofDividerAt: 0)
                let result = Self.measuredWidth(of: sidebar)
                if result > target + 0.5 {
                    // More than asked: this system's own sidebar width.
                    acceptedWidth = result
                } else if Self.isOff(result, target: target, accepted: acceptedWidth) {
                    // The divider didn't move (the window is still being laid out).
                    retrySoon()
                }
            }
            #if DEBUG
            Self.log.notice("Sidebar pinned: item \(sidebar.frame.width, format: .fixed(precision: 1)) pt (was \(current, format: .fixed(precision: 1)), correction \(self.corrections))")
            #endif
        }

        /// Whether a sidebar of `width` is neither at the pinned width nor at the one this system gave for it.
        private static func isOff(_ width: CGFloat, target: CGFloat, accepted: CGFloat?) -> Bool {
            abs(width - target) > 0.5 && abs(width - (accepted ?? target)) > 0.5
        }

        /// Counts one correction; false when the limits are reached.
        private func takeCorrection() -> Bool {
            let now = ProcessInfo.processInfo.systemUptime
            correctionTimes.removeAll { now - $0 > 1 }
            guard corrections < Self.maximumCorrections, correctionTimes.count < Self.correctionsPerSecond else { return false }
            correctionTimes.append(now)
            corrections += 1
            return true
        }

        /// Looks again in 0.3 s, once: for a divider that couldn't be moved yet, and for a correction the rate held
        /// back. Each look that moves the divider counts against `maximumCorrections`, which ends it.
        private func retrySoon() {
            guard !hasPendingRetry, corrections < Self.maximumCorrections else { return }
            hasPendingRetry = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.hasPendingRetry = false
                self.apply(onlyIfDrifted: true)
                self.reportWidth()
            }
        }

        /// The sidebar's width. DEBUG: `-debugSidebarNeverSettles YES` reports it 10 or 12 pt off whatever it is, in
        /// turns, so it never counts as pinned: the way macOS 26.4.1 behaved, to check that `apply` stays bounded.
        private static func measuredWidth(of sidebar: NSView) -> CGFloat {
            #if DEBUG
            if LaunchOptions.sidebarNeverSettles {
                debugMeasurements += 1
                return sidebar.frame.width + (debugMeasurements % 2 == 0 ? 10 : 12)
            }
            #endif
            return sidebar.frame.width
        }

        #if DEBUG
        private static var debugMeasurements = 0
        #endif
    }
}

/// Undoes SwiftUI's automatic focus of the sidebar's search field as the main window opens, only within `period` and
/// until the user clicks or types. The event monitor is removed when the period ends.
final class LaunchSearchFocus {
    /// How long after the window appears a focus counts as automatic.
    private static let period: TimeInterval = 1.1

    private var startedAt: Date?
    private var personActed = false
    private var monitor: Any?

    /// Starts the period; later calls do nothing.
    func start() {
        guard startedAt == nil else { return }
        startedAt = .now
        // A local monitor sees the click before the click reaches the field, so the focus it gives is never undone.
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.personActed = true }
            return event
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.period) { [weak self] in self?.stop() }
    }

    /// True while a focus of the search field is the automatic one: the period runs and the user hasn't clicked
    /// or typed yet.
    var undoesFocus: Bool {
        guard let startedAt, !personActed else { return false }
        return Date.now.timeIntervalSince(startedAt) <= Self.period
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
