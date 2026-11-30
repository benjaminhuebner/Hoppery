//
//  ScrollActivity.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.11.26.
//

import Observation
import SwiftUI

/// Whether a page is scrolling. SwiftUI reports every row passing a resting pointer as hovered, which costs a lot of
/// drawing, so hover and new Get pills (`PillStandIn`) wait for rest. Don't drop hit-testing while scrolling instead:
/// SwiftUI then redraws new rows' text far more often, and a sideways swipe over the hero stops early.
@MainActor
@Observable
public final class ScrollActivity {
    public static let shared = ScrollActivity()

    public var isScrolling: Bool {
        get {
            access(keyPath: \.isScrolling)
            return flag
        }
        set {
            let value = newValue || isHeld
            guard value != flag else { return }
            withMutation(keyPath: \.isScrolling) { flag = value }
        }
    }

    /// `isScrolling` without observing it, for a view's initializer: observing it there would re-evaluate every
    /// row of a list when a scroll starts and ends.
    public var isScrollingNow: Bool { flag }

    @ObservationIgnored private var flag = false
    @ObservationIgnored private var isHeld = false

    /// Keeps `isScrolling` true whatever the pages report, until released (`-debugLightRows`).
    public func hold(_ held: Bool) {
        isHeld = held
        isScrolling = held
    }

    private init() {}
}

/// Calls `action` once the page isn't scrolling. Put it in a `background` that exists only while the view waits, so
/// it is the view's only observer of `ScrollActivity`.
struct PageRestObserver: View {
    let action: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: ScrollActivity.shared.isScrolling, initial: true) { _, isScrolling in
                if !isScrolling { action() }
            }
    }
}
