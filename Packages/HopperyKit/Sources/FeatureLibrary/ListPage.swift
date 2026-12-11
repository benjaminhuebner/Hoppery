//
//  ListPage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.12.26.
//

import BrewDesign
import SwiftUI

/// The page margins of a page that is a `List`. A Mac `List` ignores `contentMargins`, so the sides are safe-area
/// padding and the top and bottom are rows (`PageRow`). The inset style adds its own space around the rows, which the
/// padding subtracts so the text starts at the page margin.
nonisolated enum ListPage {
    /// The inset style's own space before a row's content.
    static let styleSide: CGFloat = 16
    /// The inset style's own space above the first row and below the last.
    static let styleVertical: CGFloat = 10
    static let scrollPadding: CGFloat = Theme.Spacing.pageMargin - styleSide
}

/// A list row that isn't an app (a header, a notice): not selectable, no hairlines, the given space above and below.
/// The space is padding, not row insets: a Mac `List` doesn't apply vertical row insets as given.
struct PageRow: ViewModifier {
    let top: CGFloat
    let bottom: CGFloat
    var leading: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.top, top)
            .padding(.bottom, bottom)
            .listRowInsets(EdgeInsets(top: 0, leading: leading, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .selectionDisabled()
    }
}

/// An app row of a My Apps list, with the hairline under it starting at the text; none under the last row of a
/// section or under the selection.
struct AppRowStyle: ViewModifier {
    let isLast: Bool
    var isSelected = false

    func body(content: Content) -> some View {
        content
            .padding(.vertical, LibraryRowMetrics.rowPadding)
            .listRowInsets(EdgeInsets())
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + LibraryRowMetrics.textInset }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparator(isLast || isSelected ? .hidden : .visible, edges: .bottom)
    }
}

/// The space under a list page's last row, as a row (`ListPage`).
struct ListPageBottom: View {
    var body: some View {
        Color.clear
            .frame(height: Theme.Spacing.pageBottom - ListPage.styleVertical)
            .modifier(PageRow(top: 0, bottom: 0))
            .accessibilityHidden(true)
    }
}

extension View {
    /// The look of a page that is a `List`: inset rows on the page's ground, the page margins at the sides. The inset
    /// style's selection is rounded and inside the page; the plain style's spans the whole width.
    func listPageStyle() -> some View {
        listStyle(.inset)
            .scrollContentBackground(.hidden)
            .alternatingRowBackgrounds(.disabled)
            .safeAreaPadding(.horizontal, ListPage.scrollPadding)
            .scrollEdgeEffectStyle(.soft, for: .top)
    }
}
