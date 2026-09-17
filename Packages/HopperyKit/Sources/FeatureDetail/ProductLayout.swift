//
//  ProductLayout.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewDesign
import SwiftUI

/// Product page measurements that aren't design-system tokens.
nonisolated enum ProductLayout {
    /// Running text width on the product page.
    static let textWidth: CGFloat = 600
    /// Width of the Details box beside the main column: 292 pt for its rows plus the box's padding.
    static let sideWidth: CGFloat = 320
    /// Below this content width the Details card moves under the main column.
    static let columnsBreakpoint: CGFloat = 820
    /// Space between the blocks under the header that have no hairline between them (the facts row's own line to
    /// the screenshots, the screenshots to About): the space above a section's hairline, so the page keeps one
    /// rhythm (48 pt).
    static let blockGap = SectionDivider.spaceAbove
}

// MARK: - Two columns

/// The main column and the Details card side by side; under `ProductLayout.columnsBreakpoint` the card goes below,
/// after a section hairline (48 pt above, 28 below, like every other section of the page), so Details doesn't hang
/// under About or Also Installs on a bare gap. Decides in one layout pass from the proposed width, so nothing lays out
/// narrow first and jumps, and both columns keep their identity (and state) when the window crosses the breakpoint.
///
/// Its subviews, in this order: the main column, the Details card, and `ProductColumnsLayout.StackedHairline()`,
/// which is drawn only while the card is stacked under the main column.
///
/// ```swift
/// ProductColumnsLayout {
///     ProductMainColumn(…)
///     ProductDetailsCard(…)
///     ProductColumnsLayout.StackedHairline()
/// }
/// ```
struct ProductColumnsLayout: Layout {
    private let sideWidth = ProductLayout.sideWidth
    private let spacing = Theme.Spacing.xxl
    private let breakpoint = ProductLayout.columnsBreakpoint

    /// The hairline between the main column and the stacked Details card (`SectionDivider`'s rhythm).
    struct StackedHairline: View {
        var body: some View {
            SectionDivider()
                .accessibilityHidden(true)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = resolvedWidth(proposal, subviews: subviews)
        let frames = frames(width: width, subviews: subviews)
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func resolvedWidth(_ proposal: ProposedViewSize, subviews: Subviews) -> CGFloat {
        if let width = proposal.width, width.isFinite { return width }
        let main = subviews.first?.sizeThatFits(.unspecified).width ?? 0
        return main + (subviews.count > 1 ? spacing + sideWidth : 0)
    }

    /// One frame per subview: main column, Details card, divider (zero-sized, so it draws nothing, unless stacked).
    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard let main = subviews.first else { return [] }
        guard subviews.count > 1 else {
            let height = main.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            return [CGRect(x: 0, y: 0, width: width, height: height)]
        }
        let side = subviews[1]
        let hidden = CGRect.zero
        if width >= breakpoint {
            let mainWidth = max(width - sideWidth - spacing, 0)
            let mainHeight = main.sizeThatFits(ProposedViewSize(width: mainWidth, height: nil)).height
            let sideHeight = side.sizeThatFits(ProposedViewSize(width: sideWidth, height: nil)).height
            return [
                CGRect(x: 0, y: 0, width: mainWidth, height: mainHeight),
                CGRect(x: width - sideWidth, y: 0, width: sideWidth, height: sideHeight),
                hidden,
            ]
        }
        let mainHeight = main.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let sideHeight = side.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        // A hairline between the two, as between any two sections; none when the main column is empty.
        let divider = subviews.count > 2 && mainHeight > 0
            ? CGRect(x: 0, y: mainHeight, width: width,
                     height: subviews[2].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
            : hidden
        let sideTop = mainHeight > 0 ? (divider.height > 0 ? divider.maxY : mainHeight + spacing) : 0
        return [
            CGRect(x: 0, y: 0, width: width, height: mainHeight),
            CGRect(x: 0, y: sideTop, width: width, height: sideHeight),
            divider,
        ]
    }
}

/// Shows its one subview from the top down: at `progress` 0 it takes no height, at 1 the subview's own. Clipped by
/// the caller, so what is below moves down as the content comes into view and nothing draws over anything else
/// (sections that slid while others faded in did, which is why late data otherwise goes in without animating).
/// The product page opens a gallery with it that was found after the page showed.
struct RevealLayout: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(proposal)
        return CGSize(width: size.width, height: size.height * min(max(progress, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
