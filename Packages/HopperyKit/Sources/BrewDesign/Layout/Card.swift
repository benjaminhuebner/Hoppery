//
//  Card.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import SwiftUI

// MARK: - Card chrome

extension View {
    /// Makes this view a surface card: `brewSurface` background, a 1 pt hairline border and content clipped to the
    /// shape. No shadow.
    ///
    /// With `hoverable`, `brewHoverFill` is laid over the surface on hover and the card publishes `isCardHovered` so
    /// images inside can `.hoverZoom()`. The hover state lives in this modifier, so the content doesn't re-render on
    /// hover. Never hoverable on rows of a scrolling list.
    ///
    /// ```swift
    /// VStack { … }
    ///     .padding(Theme.Spacing.cardPadding)
    ///     .cardChrome()
    /// ```
    public func cardChrome(radius: CGFloat = Theme.Radius.card, hoverable: Bool = false) -> some View {
        modifier(CardChromeModifier(radius: radius, hoverable: hoverable))
    }
}

private struct CardChromeModifier: ViewModifier {
    let radius: CGFloat
    let hoverable: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let showsHover = isHovered && !ScrollActivity.shared.isScrolling
        content
            .environment(\.isCardHovered, showsHover)
            .clipShape(shape)
            .contentShape(shape)
            .background {
                ZStack {
                    shape.fill(Color.brewSurface)
                    if hoverable {
                        shape.fill(Color.brewHoverFill).opacity(showsHover ? 1 : 0)
                    }
                }
            }
            .overlay {
                shape.strokeBorder(Color.brewHairline, lineWidth: 1)
            }
            // Hover tracking only where it's used: every tracked view costs hit-testing on every scrolled frame.
            .modifier(HoverTracking(isEnabled: hoverable) { hovering in
                withAnimation(Theme.Motion.hover) { isHovered = hovering }
            })
    }
}

private struct HoverTracking: ViewModifier {
    let isEnabled: Bool
    let action: (Bool) -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content.onHover(perform: action)
        } else {
            content
        }
    }
}

/// A surface card with `cardPadding` around its content.
///
/// Only for groups of settings-like rows and for notices: lists of apps sit directly on the canvas, separated by
/// hairlines. Never a card inside a card, never a shadow.
///
/// ```swift
/// Card {
///     VStack(alignment: .leading, spacing: Theme.Spacing.s) {
///         Text("Information").panelTitle()
///         …
///     }
/// }
/// ```
public struct Card<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(Theme.Spacing.cardPadding)
            .cardChrome()
    }
}

// MARK: - Card button style

/// A button or `NavigationLink` whose whole label is a card: surface, hover highlight, press scale 0.985.
/// For cards that hold their own controls (a Get pill), use `.cardChrome(hoverable: true)` on a container
/// and keep the link and the control side by side instead of nesting buttons.
///
/// ```swift
/// NavigationLink(value: StoreRoute.collection(collection.id)) { tile }
/// .buttonStyle(.brewCard)
/// ```
public struct CardButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        PressScale(isPressed: configuration.isPressed, scale: 0.985) {
            configuration.label
                .cardChrome(hoverable: true)
        }
    }
}

extension ButtonStyle where Self == CardButtonStyle {
    /// A whole-card button with hover and press feedback. See `CardButtonStyle`.
    public static var brewCard: CardButtonStyle { CardButtonStyle() }
}

#Preview("Cards") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.cardGap) {
            Card {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Information").panelTitle()
                    Text("A resting card: surface and hairline.").secondaryText()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Hover me").cardTitle()
                Text("The hover fill lays over the surface.").secondaryText()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.cardPadding)
            .cardChrome(hoverable: true)
            Button {} label: {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("Card button").cardTitle()
                    Text("Press scale 0.985.").secondaryText()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.cardPadding)
            }
            .buttonStyle(.brewCard)
        }
        .frame(width: 320)
    }
    .frame(width: 800, height: 380)
}
