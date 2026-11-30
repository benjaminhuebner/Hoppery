//
//  Card.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import SwiftUI

// MARK: - Card chrome

extension View {
    /// Makes this view a surface card. With `hoverable` it highlights on hover and publishes `isCardHovered` for
    /// `.hoverZoom()`; the hover state lives here so the content doesn't re-render. Never hoverable in scrolling lists.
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

/// A padded surface card, only for groups of settings-like rows and for notices (app lists sit on the canvas).
/// Never nested.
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

/// A button or `NavigationLink` whose whole label is a card. For cards holding their own controls (a Get pill), use
/// `.cardChrome(hoverable: true)` on a container and keep link and control side by side instead of nesting buttons.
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
