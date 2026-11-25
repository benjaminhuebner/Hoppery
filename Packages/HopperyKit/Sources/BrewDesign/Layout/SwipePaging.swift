//
//  SwipePaging.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.11.26.
//

import SwiftUI

/// Sideways rows that page by a light swipe: a swipe that moves the row more than a few points goes on to the next
/// item (or back to the previous one), however gently it was made.
///
/// SwiftUI's `.paging` and `.viewAligned` snap to the item nearest to where the swipe would end, and on the Mac a
/// gentle swipe ends close to where it started, so the row springs back (under about 240 pt). This keeps the system's
/// snapping and only moves the end of such a swipe past the middle of the next item. A long swipe goes as far as it
/// goes.
///
/// A target behavior is told only where the scroll would end, so `swipePaging(_:)` records where it began from the
/// scroll phase.
///
/// ```swift
/// ScrollView(.horizontal) { LazyHStack { … }.scrollTargetLayout() }
///     .swipePaging(SwipePaging.viewAligned(step: 479))
/// ```
public struct SwipePaging<Base: ScrollTargetBehavior>: ScrollTargetBehavior {
    let base: Base
    /// The distance from one item to the next (width and spacing); nil: the scroll view's width.
    let step: CGFloat?
    let origin: SwipeOrigin

    /// More than a finger's jitter, less than any deliberate swipe.
    static var threshold: CGFloat { 20 }

    public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if let start = origin.start {
            let step = step ?? context.containerSize.width
            let travel = target.rect.minX - start
            // Past the middle of the next (or previous) item, unless the swipe already goes further.
            if travel > Self.threshold {
                target.rect.origin.x = max(target.rect.minX, start + step * 0.6)
            } else if travel < -Self.threshold {
                target.rect.origin.x = min(target.rect.minX, start - step * 0.6)
            }
        }
        base.updateTarget(&target, context: context)
    }
}

public extension SwipePaging where Base == ViewAlignedScrollTargetBehavior {
    /// A row of items `step` apart (nil: the scroll view's width), aligned to their leading edges, snapping as
    /// `limitBehavior` says (`.alwaysByOne`: never more than one item per swipe).
    static func viewAligned(
        step: CGFloat?, limitBehavior: ViewAlignedScrollTargetBehavior.LimitBehavior = .automatic
    ) -> SwipePaging {
        SwipePaging(base: .viewAligned(limitBehavior: limitBehavior), step: step, origin: SwipeOrigin())
    }
}

public extension SwipePaging where Base == PagingScrollTargetBehavior {
    /// Pages as wide as the scroll view.
    static var paging: SwipePaging {
        SwipePaging(base: .paging, step: nil, origin: SwipeOrigin())
    }
}

/// Where the row stood when the fingers went down, as a scroll target counts it; nil between swipes.
public final class SwipeOrigin: @unchecked Sendable {
    nonisolated(unsafe) var start: CGFloat?

    nonisolated init() {}
}

extension View {
    /// Snaps like `behavior` and pages by a light swipe (`SwipePaging`).
    public func swipePaging<Base>(_ behavior: SwipePaging<Base>) -> some View {
        modifier(SwipePagingModifier(behavior: behavior))
    }
}

private struct SwipePagingModifier<Base: ScrollTargetBehavior>: ViewModifier {
    let behavior: SwipePaging<Base>
    // One per row for its whole life: the phase handler writes where a swipe began, the behavior reads it.
    @State private var origin = SwipeOrigin()

    func body(content: Content) -> some View {
        content
            .scrollTargetBehavior(SwipePaging(base: behavior.base, step: behavior.step, origin: origin))
            .onScrollPhaseChange { old, new, context in
                if new == .interacting, old != .interacting {
                    // In the targets' terms: they count from the first item's place, past the leading inset.
                    origin.start = context.geometry.contentOffset.x + context.geometry.contentInsets.leading
                } else if new == .idle {
                    origin.start = nil
                }
            }
    }
}
