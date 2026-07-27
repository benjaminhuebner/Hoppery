//
//  Hover.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import SwiftUI

// MARK: - Hover environment

extension EnvironmentValues {
    /// True while the pointer is over the enclosing card (`.cardChrome(hoverable: true)`, `CardButtonStyle`,
    /// `.hoverScope()`). Only views that read it update on hover, e.g. `.hoverZoom()`.
    @Entry var isCardHovered: Bool = false
}

extension View {
    /// Scales this view to 103 % while the enclosing card is hovered. Put it on the image inside a clipped card, so
    /// the image zooms within its frame. No zoom with Reduce Motion.
    func hoverZoom() -> some View {
        modifier(HoverZoomModifier())
    }

    /// Publishes `isCardHovered` for this subtree without drawing card chrome. The hover state lives in this
    /// modifier, so the content doesn't re-render on hover.
    public func hoverScope() -> some View {
        modifier(HoverScopeModifier())
    }

    /// A `brewHoverFill` background while the pointer is over this view. For a single clickable row; never on rows of
    /// a scrolling list (each tracked view is hit-tested on every scrolled frame).
    public func hoverHighlight() -> some View {
        modifier(HoverHighlightModifier())
    }
}

private struct HoverZoomModifier: ViewModifier {
    private let scale: CGFloat = 1.03
    @Environment(\.isCardHovered) private var isHovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered && !reduceMotion ? scale : 1)
            .animation(Theme.Motion.smooth, value: isHovered)
    }
}

private struct HoverScopeModifier: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .environment(\.isCardHovered, isHovered && !ScrollActivity.shared.isScrolling)
            .onHover { isHovered = $0 }
    }
}

private struct HoverHighlightModifier: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background {
                Rectangle()
                    .fill(.brewHoverFill)
                    .opacity(isHovered && !ScrollActivity.shared.isScrolling ? 1 : 0)
            }
            .onHover { hovering in
                withAnimation(Theme.Motion.hover) { isHovered = hovering }
            }
    }
}
