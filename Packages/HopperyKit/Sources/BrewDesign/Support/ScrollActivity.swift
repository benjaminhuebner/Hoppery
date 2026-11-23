//
//  ScrollActivity.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.11.26.
//

import Observation
import SwiftUI

/// Whether a page is being scrolled right now.
///
/// While a page scrolls under a resting pointer, SwiftUI reports every card and row that passes as hovered, and
/// their hover effects cost a lot of drawing. So nothing shows as hovered while this is true, and a Get pill that
/// comes into view meanwhile is a picture of the button until the page rests (`PillStandIn`). `PageScroll` sets it
/// from the scroll view's phase.
///
/// Don't take the content out of hit-testing while scrolling instead: SwiftUI then redraws every new row's text
/// far more often, and a sideways swipe over the hero stops early.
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

/// Calls `action` when the page isn't scrolling: at once when it rests already, else when it comes to rest. Put it
/// in a `background` that exists only while the view waits, so it is the view's only observer of `ScrollActivity`.
///
/// ```swift
/// .background { if !isLive { PageRestObserver { isLive = true } } }
/// ```
struct PageRestObserver: View {
    let action: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: ScrollActivity.shared.isScrolling, initial: true) { _, isScrolling in
                if !isScrolling { action() }
            }
    }
}
