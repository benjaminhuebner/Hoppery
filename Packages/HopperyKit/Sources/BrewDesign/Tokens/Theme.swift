//
//  Theme.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.07.26.
//

import SwiftUI

/// Layout tokens. Colors live on `Color` (`.brewCanvas`, `.brewAction` …), fonts in `Theme.Typography`, animations
/// in `Theme.Motion`. A view never invents a size, color or spacing: it takes the nearest token.
nonisolated public enum Theme {
    /// Spacing scale on a 4-pt grid. Inside a component use `xxs`–`xxxl`; the named tokens below set the rhythm of
    /// pages, sections, groups, grids and rows, the same on every screen.
    public enum Spacing {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
        public static let xxxl: CGFloat = 40

        // MARK: Page

        /// Leading/trailing page margin. Horizontal scrollers apply it with `contentMargins`.
        public static let pageMargin: CGFloat = 40
        /// The toolbar's bottom edge to the page title, and to the product page's banner.
        public static let pageTop: CGFloat = 16
        /// The end of a page; the console inset in expert mode comes on top.
        public static let pageBottom: CGFloat = 48
        /// Page header to the control row, and control row (or header) to the first content.
        public static let headerGap: CGFloat = 24

        // MARK: Sections and groups

        /// A section title to its content.
        public static let titleGap: CGFloat = 16
        /// Between groups of one list: Installed sections, Updates groups, each Mac, Activity groups.
        public static let groupGap: CGFloat = 36
        /// A list group's header to its first row.
        public static let groupHeaderGap: CGFloat = 8

        // MARK: Grids and rows

        /// Between items in a row or grid (lockups, tiles), horizontally.
        public static let itemGap: CGFloat = 20
        /// Between rows of a grid of lockups or tiles.
        public static let itemRowGap: CGFloat = 24
        /// Between side-by-side list columns (`RowBlocks`, Charts' periods). Compact layouts use `itemGap`.
        public static let columnGap: CGFloat = 40
        /// Vertical padding of a hairline row in store lists and charts. Management rows with a 40 pt icon use 8,
        /// Updates rows (they carry release notes) 12.
        public static let rowPadding: CGFloat = 10
        /// Between rows that have no hairlines: `ListCard`, popover rows.
        public static let rowGap: CGFloat = 12

        // MARK: Cards and chips

        /// Inner padding of cards.
        public static let cardPadding: CGFloat = 16
        public static let cardGap: CGFloat = 16
        /// `ChipFlow` spacing and line spacing.
        public static let chipGap: CGFloat = 10
    }

    /// Corner radii, one per kind of shape. Always draw them as `.continuous` rounded rectangles.
    public enum Radius {
        /// Cards, row groups and notices.
        public static let card: CGFloat = 12
        /// Hero cards and the product page's banner.
        public static let hero: CGFloat = 20
        /// Small rounded shapes: hover highlights, small tiles and their placeholders.
        public static let chip: CGFloat = 10
        /// Images, screenshots and tiles.
        public static let image: CGFloat = 12
        /// Thumbnails in the screenshot viewer's strip.
        public static let thumb: CGFloat = 6

        /// The macOS icon squircle radius for a square of `size` points (22.37 % of the side).
        public static func icon(for size: CGFloat) -> CGFloat { size * 0.2237 }
    }

    /// App icon frame sizes. macOS icons contain their own squircle and margin (the artwork is about 80 % of the
    /// frame): show them unmasked.
    public enum IconSize {
        /// Management rows: Installed, Activity, Settings lists.
        public static let row: CGFloat = 40
        /// Every ranked row: charts, Top Apps.
        public static let ranked: CGFloat = 48
        /// Store list rows (`AppListRow`), Updates rows, and the icons of a collection strip and a category card.
        public static let listCard: CGFloat = 56
        /// Discover's Top Apps rows and the featured lockup.
        public static let list: CGFloat = 80
        /// The app lockup (`AppCard`), and a single large icon: the uninstall sheet, a source's header.
        public static let card: CGFloat = 96
        /// The product page's header, a Trending card, the featured card without a screenshot.
        public static let product: CGFloat = 128

        /// Share of the frame covered by the icon body on the macOS icon grid (824 of 1024 pt).
        static let gridScale: CGFloat = 0.805
    }

    /// Maximum width of running text such as descriptions (about 70 characters per line).
    public static let textWidth: CGFloat = 640
}
