//
//  PagingArrows.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import SwiftUI

// MARK: - Glass circle button

/// A round Liquid Glass button for controls that float: paging arrows over shelves, heroes and the gallery, the
/// screenshot viewer's arrows and close button. Nothing on the plain canvas is glass.
public struct GlassCircleButton: View {
    private let systemImage: String
    private let label: String
    private let diameter: CGFloat
    private let symbolSize: CGFloat
    private let tint: Color?
    private let action: () -> Void

    /// - Parameters:
    ///   - label: what it does, for the tooltip and VoiceOver ("Next").
    ///   - tint: an optional tint of the glass, e.g. dark over bright pictures.
    public init(systemImage: String, label: String, diameter: CGFloat = 34, symbolSize: CGFloat = 13,
                tint: Color? = nil, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.label = label
        self.diameter = diameter
        self.symbolSize = symbolSize
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: diameter, height: diameter)
                .contentShape(.circle)
                .glassEffect(glass, in: .circle)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var glass: Glass {
        if let tint { Glass.regular.tint(tint).interactive() } else { Glass.regular.interactive() }
    }
}

// MARK: - Hover paging

public enum HoverPaging {
    public static let buttonSize: CGFloat = 34
}

extension View {
    /// Round glass previous/next buttons over a row that scrolls sideways, shown while the pointer is over it and
    /// hidden at the ends. With a mouse these are the way through the row.
    /// - Parameters:
    ///   - inset: how far the buttons sit inside the row's edges.
    ///   - go: called with -1 or 1.
    public func hoverPaging(
        canGoBack: Bool, canGoForward: Bool, inset: CGFloat = 12, go: @escaping (Int) -> Void
    ) -> some View {
        overlay {
            HoverPagingArrows(canGoBack: canGoBack, canGoForward: canGoForward, go: go)
                .padding(.horizontal, inset)
                .frame(height: HoverPaging.buttonSize)
        }
        .hoverScope()
    }
}

/// Round glass previous/next buttons over a horizontal row, built only while the pointer is over it
/// (`isCardHovered`).
struct HoverPagingArrows: View {
    let canGoBack: Bool
    let canGoForward: Bool
    var diameter: CGFloat = HoverPaging.buttonSize
    var symbolSize: CGFloat = 13
    var tint: Color? = nil
    let go: (Int) -> Void

    @Environment(\.isCardHovered) private var isHovered

    init(canGoBack: Bool, canGoForward: Bool, diameter: CGFloat = HoverPaging.buttonSize, symbolSize: CGFloat = 13,
         tint: Color? = nil, go: @escaping (Int) -> Void) {
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.diameter = diameter
        self.symbolSize = symbolSize
        self.tint = tint
        self.go = go
    }

    var body: some View {
        HStack {
            if isHovered, canGoBack {
                arrow("chevron.left", label: "Previous") { go(-1) }
            }
            Spacer()
            if isHovered, canGoForward {
                arrow("chevron.right", label: "Next") { go(1) }
            }
        }
        .animation(Theme.Motion.hover, value: isHovered)
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        GlassCircleButton(systemImage: symbol, label: label, diameter: diameter, symbolSize: symbolSize, tint: tint,
                          action: action)
            .transition(.opacity)
    }
}
