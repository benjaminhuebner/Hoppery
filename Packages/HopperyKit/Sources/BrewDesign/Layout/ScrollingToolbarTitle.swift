//
//  ScrollingToolbarTitle.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import SwiftUI

/// Shows the page title small in the toolbar once the page's large title has scrolled under it, with a short rise
/// (only a crossfade with Reduce Motion).
struct ScrollingToolbarTitle: ViewModifier {
    let title: String
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageVisibility) private var visibility

    // About the large title's height.
    private static let threshold: CGFloat = 44

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > Self.threshold
            } action: { _, shown in
                withBrewAnimation(.smooth(duration: 0.25)) { isShown = shown }
            }
            .toolbar {
                if visibility.isShown {
                    ToolbarItem(placement: .navigation) {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .padding(.leading, 10)
                            .opacity(isShown ? 1 : 0)
                            .offset(y: isShown || reduceMotion ? 0 : 6)
                            .accessibilityHidden(!isShown)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
    }
}

extension View {
    /// On a page's scroll view: the toolbar shows `title` once the page's large title has scrolled under it.
    /// `PageScroll` applies it; use it directly only on a page that builds its own scroll view.
    public func scrollingToolbarTitle(_ title: String) -> some View {
        modifier(ScrollingToolbarTitle(title: title))
    }
}
