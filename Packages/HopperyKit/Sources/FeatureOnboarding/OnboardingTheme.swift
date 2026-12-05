//
//  OnboardingTheme.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.10.26.
//

import AppKit
import BrewDesign
import SwiftUI

// The onboarding uses the app's tokens (`Theme`, `Color.brew…`); only its own sizes are defined here.

/// Layout of the onboarding window: 900 × 620, the beer panel on the left, the step on the right and a 64-point
/// footer under it. Every step fits; a step only scrolls if it grows past the window, or on a screen too low for
/// the 620 points (`fittingHeight`).
enum OnboardingMetrics {
    static let size = CGSize(width: 900, height: 620)
    /// The lowest the sheet gets on a low screen; the page scrolls above the footer then.
    static let minimumHeight: CGFloat = 460
    /// What the store window's content has under the sheet while the onboarding is up (690 points for the 620-point
    /// sheet), and the window's toolbar above its content.
    static let windowChrome: CGFloat = 70
    static let windowToolbar: CGFloat = 52

    /// The sheet's height on this screen: 620 points wherever they fit under the menu bar and above the Dock with
    /// the window's toolbar; less on a low screen, so the footer never ends up below the screen's edge.
    static func fittingHeight(screenHeight: CGFloat? = usableScreenHeight) -> CGFloat {
        guard let screenHeight else { return size.height }
        return min(size.height, max(minimumHeight, screenHeight - windowToolbar - windowChrome))
    }

    /// The main screen's height between the menu bar and the Dock.
    static var usableScreenHeight: CGFloat? {
        #if DEBUG
        if let played = OnboardingDebug.screenHeight { return played }
        #endif
        return NSScreen.main?.visibleFrame.height
    }
    /// Width of the beer panel on the left.
    static let panelWidth: CGFloat = 300
    /// Every step starts `contentTop` below the window's top edge, so the title stays put from step to step.
    static let contentTop: CGFloat = 64
    /// The permission pages' progress (`PermissionProgress`) above their title: where it sits, its bars, its height
    /// with the names, and where the title starts under it (the same on each of those pages).
    static let progressTop: CGFloat = 28
    static let progressBar: CGFloat = 6
    static let progressHeight: CGFloat = 32
    static let contentTopUnderProgress: CGFloat = progressTop + progressHeight + Theme.Spacing.xxl
    static let contentBottom: CGFloat = Theme.Spacing.xl
    /// Under a permission page: room for the line above the footer (`PermissionAlternativeLine`), 16 above it.
    static let alternativeRoom: CGFloat = 48
    /// Leading and trailing margin of the step and of the footer under it: the column is 488 points wide, one right
    /// edge for every element.
    static let contentMargin: CGFloat = 56
    static let footerHeight: CGFloat = 64
    static let footerBottom: CGFloat = Theme.Spacing.xs
    /// Space between the lead sentence and what follows it (cards, pictures, the setup group).
    static let groupTop: CGFloat = Theme.Spacing.xl
    /// The one column every page uses: lead, feature list, cards, pictures and rows share its right edge.
    static let columnWidth: CGFloat = size.width - panelWidth - 2 * contentMargin
    /// A numbered step's badge, and how far its content is indented under its title (badge + 12).
    static let stepBadge: CGFloat = 22
    static let stepContentInset: CGFloat = stepBadge + Theme.Spacing.m
    /// Height of a permission page's action row (button and caption, or the granted line in its place).
    static let actionRowHeight: CGFloat = 32
}

/// The onboarding's colors: the app's tokens, plus the terminal's fixed colors.
nonisolated enum OnboardingColor {
    static let window = Color.brewCanvas
    static let text = Color.brewTextPrimary
    /// Secondary label: leads, descriptions, captions.
    static let text2 = Color.brewTextSecondary
    /// Card and group fill.
    static let box = Color.brewSurface
    /// Borders and the lines between the rows of a group.
    static let separator = Color.brewHairline
    /// Empty progress tracks: the gray of an empty glass.
    static let track = Color.brewVessel
    /// The empty part of the glass on the left: the app icon's tile, so the beer stands on the icon's brown.
    static var glass: LinearGradient {
        LinearGradient(gradient: Color.brewTileGradient, startPoint: .top, endPoint: .bottom)
    }
    /// Label on the action fill (`brewAction`).
    static let onAccent = Color.brewOnAction
    /// Done: the system's green, so a granted permission reads as success at a glance.
    static let success = Color.green

    // Terminal: the same in both appearances.
    static let terminal = Color.srgb(0x161514)
    static let terminalText = Color.srgb(0xE6E1DA)
    static let terminalCommand = Color.srgb(0xFFC542)
    static let terminalQuiet = Color.srgb(0xE6E1DA, alpha: 0.6)
    static let terminalError = Color.srgb(0xFF8A7A)
}

/// The onboarding's type scale. Nothing is smaller than 12 points.
enum OnboardingFont {
    static let title = Font.system(size: 26, weight: .bold)
    static let lead = Font.system(size: 14)
    /// A numbered step's title on the password page.
    static let stepTitle = Font.system(size: 14, weight: .semibold)
    static let cardTitle = Theme.Typography.cardTitle
    static let rowTitle = Theme.Typography.rowTitle
    static let body = Theme.Typography.body
    static let small = Theme.Typography.secondary
    static let terminal = Theme.Typography.code
}
