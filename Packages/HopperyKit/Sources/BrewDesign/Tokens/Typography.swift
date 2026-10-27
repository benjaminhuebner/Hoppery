//
//  Typography.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.07.26.
//

import SwiftUI

// MARK: - Fonts

extension Theme {
    /// The type scale: SF Pro only, at its normal width; no serif, no italic, no display cuts.
    ///
    /// Rules: nothing below 11 pt (onboarding: nothing below 12). No capitals made by code (no uppercase text case)
    /// and no letter spacing. Tertiary is never information text (it is below 4.5 : 1).
    ///
    /// Prefer the matching view modifiers (`.pageTitle()`, `.cardTitle()` …): they also set the color, line
    /// spacing and heading traits.
    public enum Typography {
        public static let pageTitle = Font.system(size: 34, weight: .semibold)
        /// Hero card title, white on the image scrim.
        public static let heroTitle = Font.system(size: 28, weight: .bold)
        /// The app's name on its product page.
        public static let productName = Font.system(size: 28, weight: .bold)
        public static let sectionTitle = Font.system(size: 22, weight: .semibold)
        /// A rank before a name (charts, Top Apps): monospaced digits, drawn in tertiary (decoration).
        public static let rank = Font.system(size: 14, weight: .semibold).monospacedDigit()
        /// A figure in the product page's facts row (downloads, version, size): monospaced digits.
        public static let figure = Font.system(size: 17, weight: .semibold).monospacedDigit()
        /// List group headers (`LibrarySectionHeader`), group titles on the Homebrew page, sheet and popover titles.
        public static let panelTitle = Font.system(size: 17, weight: .semibold)
        /// "See All" and other trailing links.
        public static let seeAll = Font.system(size: 13)
        /// App name in grids and on cards.
        public static let cardTitle = Font.system(size: 15, weight: .semibold)
        /// Every name in a row, ranked and unranked alike.
        public static let rowTitle = Font.system(size: 13, weight: .semibold)
        /// Running text (use with `bodyLineSpacing`).
        public static let body = Font.system(size: 13)
        /// Lines under names, facts, labels of facts.
        public static let secondary = Font.system(size: 12)
        /// Notes and small captions ("Because you use Xcode", "Yesterday"). The smallest size in the app.
        public static let caption = Font.system(size: 11)
        /// A group label inside a popover, sheet or card, in sentence case. Never above a headline.
        public static let groupLabel = Font.system(size: 12, weight: .semibold)
        public static let console = Font.system(size: 11, weight: .regular, design: .monospaced)
        /// Commands, paths and identifiers set in running text.
        public static let code = Font.system(size: 12, design: .monospaced)

        /// Extra leading for body text.
        public static let bodyLineSpacing: CGFloat = 3
    }
}

// MARK: - Text styles

extension View {
    /// Page title: primary text, heading.
    public func pageTitle() -> some View {
        font(Theme.Typography.pageTitle)
            .foregroundStyle(.brewTextPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    /// The line under a page title: body size, secondary text.
    public func pageSubtitle() -> some View {
        font(Theme.Typography.body)
            .foregroundStyle(.brewTextSecondary)
    }

    /// Hero title: white, one line, for text over a picture.
    public func heroTitle() -> some View {
        font(Theme.Typography.heroTitle)
            .foregroundStyle(.white)
            .lineLimit(1)
    }

    /// Section title: primary text, heading.
    public func sectionTitle() -> some View {
        font(Theme.Typography.sectionTitle)
            .foregroundStyle(.brewTextPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    /// Title inside a panel or list card: primary text, heading.
    public func panelTitle() -> some View {
        font(Theme.Typography.panelTitle)
            .foregroundStyle(.brewTextPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    /// App name on a card: primary text.
    public func cardTitle() -> some View {
        font(Theme.Typography.cardTitle)
            .foregroundStyle(.brewTextPrimary)
    }

    /// App name in a list row: primary text.
    public func rowTitle() -> some View {
        font(Theme.Typography.rowTitle)
            .foregroundStyle(.brewTextPrimary)
    }

    /// Running text: primary text with `bodyLineSpacing`.
    public func bodyText() -> some View {
        font(Theme.Typography.body)
            .foregroundStyle(.brewTextPrimary)
            .lineSpacing(Theme.Typography.bodyLineSpacing)
    }

    public func secondaryText() -> some View {
        font(Theme.Typography.secondary)
            .foregroundStyle(.brewTextSecondary)
    }

    /// Notes ("Because you use Xcode") and small captions ("Yesterday").
    public func captionText() -> some View {
        font(Theme.Typography.caption)
            .foregroundStyle(.brewTextSecondary)
    }

    /// Group label inside a popover, sheet or card: 12 semibold, secondary, one line, sentence case. Never above a
    /// headline.
    public func groupLabel() -> some View {
        font(Theme.Typography.groupLabel)
            .foregroundStyle(.brewTextSecondary)
            .lineLimit(1)
    }
}

#Preview("Typography") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Discover").pageTitle()
            Text("Mac Essentials").sectionTitle()
            Text("Trending").panelTitle()
            Text("Rectangle").cardTitle()
            Text("Raycast").rowTitle()
            Text("Rectangle moves and resizes windows with keyboard shortcuts or by dragging them to the screen edges.")
                .bodyText()
                .frame(width: 320, alignment: .leading)
            Text("Snap windows with keys or drag").secondaryText()
            Text("Because you use Xcode").captionText()
            Text("In progress").groupLabel()
            Text("Downloads").secondaryText()
            Text("1,234").font(Theme.Typography.figure)
        }
    }
    .frame(width: 900, height: 520)
}
