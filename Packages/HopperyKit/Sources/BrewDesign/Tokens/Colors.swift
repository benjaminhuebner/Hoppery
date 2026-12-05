//
//  Colors.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.07.26.
//

import AppKit
import SwiftUI

// MARK: - Color tokens

/// Hoppery's color tokens, each resolved per appearance. Text and accent are the system's, so increased contrast and
/// the user's accent apply. No success color: finished states show `checkmark.circle.fill` in `brewTextSecondary`.
nonisolated extension Color {
    /// Window content background.
    public static let brewCanvas = Color(nsColor: BrewPalette.canvas)
    /// Cards and panels.
    public static let brewSurface = Color(nsColor: BrewPalette.surface)
    /// Sheet and popover backgrounds only (never a hover color).
    public static let brewSurfaceRaised = Color(nsColor: BrewPalette.surfaceRaised)
    /// Hairline around surfaces, instead of shadows.
    public static let brewHairline = Color(nsColor: BrewPalette.hairline)
    /// Chips, inputs, placeholders and the stage behind images.
    public static let brewFill = Color(nsColor: BrewPalette.fill)
    public static let brewTextPrimary = Color(nsColor: BrewPalette.textPrimary)
    public static let brewTextSecondary = Color(nsColor: BrewPalette.textSecondary)
    /// Decoration only: rank digits, placeholder glyphs, disabled labels, inactive page dots. Never information text
    /// (it is below 4.5 : 1).
    public static let brewTextTertiary = Color(nsColor: BrewPalette.textTertiary)
    /// The accent: selection, focus, switches, the selected onboarding card. The system accent color (the app's
    /// gold unless the user chose another one). Never an action fill: that is `brewAction`.
    public static let brewGold = Color(nsColor: BrewPalette.gold)
    /// The one action color, fixed whatever accent the user chose: Get, Update, Install, Reinstall, Update All,
    /// "Update to x", onboarding's primary button.
    public static let brewAction = Color(nsColor: BrewPalette.action)
    /// The label drawn on `brewAction`.
    public static let brewOnAction = Color(nsColor: BrewPalette.onAction)
    /// Warning symbols: notice cards, a failed toast, a failed command in the console, the download indicator's
    /// failure (system orange).
    public static let brewWarning = Color(nsColor: .systemOrange)
    /// The screenshot viewer's ground: white in light mode, near black in dark.
    public static let brewLightbox = Color(nsColor: BrewPalette.lightbox)
    /// Accent text on canvas or surface: links, "See All".
    public static let brewGoldText = Color(nsColor: BrewPalette.goldText)
    /// Top of the app icon's tile.
    public static let brewTileTop = Color.srgb(0x7A512B)
    /// Bottom of the app icon's tile.
    public static let brewTileBottom = Color.srgb(0x33200E)
    /// Top of the install liquid.
    public static let brewLiquidTop = Color(nsColor: BrewPalette.liquidTop)
    /// Bottom of the install liquid.
    public static let brewLiquidBottom = Color(nsColor: BrewPalette.liquidBottom)
    /// Foam head and bubbles.
    public static let brewFoam = Color(nsColor: BrewPalette.foam)
    /// Destructive actions and failures only (system red).
    public static let brewDanger = Color(nsColor: .systemRed)
    /// The one hover overlay, laid over the resting fill at the shape's radius.
    public static let brewHoverFill = Color(nsColor: BrewPalette.hoverFill)
    /// The empty glass of the filling install button: neutral gray, like a button's bezel.
    public static let brewVessel = Color(nsColor: BrewPalette.vessel)

    /// The liquid gradient (top → bottom), shared by the Get pill and progress bars.
    static let brewLiquidGradient = Gradient(colors: [.brewLiquidTop, .brewLiquidBottom])
    /// The app icon's tile (top → bottom): the onboarding's beer panel.
    public static let brewTileGradient = Gradient(colors: [.brewTileTop, .brewTileBottom])
}

nonisolated extension Color {
    /// A fixed sRGB color from a hex value.
    public static func srgb(_ hex: UInt32, alpha: CGFloat = 1) -> Color {
        Color(nsColor: BrewPalette.srgb(hex, alpha: alpha))
    }
}

/// The tokens as `ShapeStyle` shorthand (`.foregroundStyle(.brewTextPrimary)`), one per `Color` token.
nonisolated extension ShapeStyle where Self == Color {
    public static var brewCanvas: Color { Color.brewCanvas }
    public static var brewSurface: Color { Color.brewSurface }
    public static var brewSurfaceRaised: Color { Color.brewSurfaceRaised }
    public static var brewHairline: Color { Color.brewHairline }
    public static var brewFill: Color { Color.brewFill }
    public static var brewTextPrimary: Color { Color.brewTextPrimary }
    public static var brewTextSecondary: Color { Color.brewTextSecondary }
    public static var brewTextTertiary: Color { Color.brewTextTertiary }
    public static var brewGold: Color { Color.brewGold }
    public static var brewAction: Color { Color.brewAction }
    public static var brewOnAction: Color { Color.brewOnAction }
    public static var brewWarning: Color { Color.brewWarning }
    public static var brewLightbox: Color { Color.brewLightbox }
    public static var brewGoldText: Color { Color.brewGoldText }
    public static var brewTileTop: Color { Color.brewTileTop }
    public static var brewTileBottom: Color { Color.brewTileBottom }
    public static var brewLiquidTop: Color { Color.brewLiquidTop }
    public static var brewLiquidBottom: Color { Color.brewLiquidBottom }
    public static var brewFoam: Color { Color.brewFoam }
    public static var brewDanger: Color { Color.brewDanger }
    public static var brewHoverFill: Color { Color.brewHoverFill }
    public static var brewVessel: Color { Color.brewVessel }
}

// MARK: - Dynamic NSColor construction

/// The token values as dynamic `NSColor`s, created once (no asset catalog).
nonisolated private enum BrewPalette {
    // Light surfaces, lines and fills are the icon tile's violet gray at a few percent, not black.
    static let canvas = dynamic("BrewCanvas", light: 0xFBFBFD, dark: 0x1E1E1F)
    static let surface = dynamic("BrewSurface", light: 0x28244F, lightAlpha: 0.047, dark: 0xFFFFFF, darkAlpha: 0.05)
    static let surfaceRaised = dynamic("BrewSurfaceRaised", light: 0xFAFAFC, dark: 0x343437)
    static let hairline = dynamic("BrewHairline", light: 0x28244F, lightAlpha: 0.10, dark: 0xFFFFFF, darkAlpha: 0.07)
    static let fill = dynamic("BrewFill", light: 0x28244F, lightAlpha: 0.07, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let textPrimary = NSColor.labelColor
    static let textSecondary = NSColor.secondaryLabelColor
    static let textTertiary = NSColor.tertiaryLabelColor
    static let gold = NSColor.controlAccentColor
    static let action = dynamic("BrewAction", light: 0xFFC214, dark: 0xFFCA2B)
    // Dark brown: white doesn't read on a yellow fill (1.5 : 1).
    static let onAction = dynamic("BrewOnAction", light: 0x1F1407, dark: 0x1F1407)
    static let lightbox = dynamic("BrewLightbox", light: 0xFFFFFF, dark: 0x111113)
    // Deep enough for text on the light canvas (5.2 : 1).
    static let goldText = dynamic("BrewAccentText", light: 0xA85300, dark: 0xFFCA2B)
    static let liquidTop = dynamic("BrewLiquidTop", light: 0xFFD643, dark: 0xFFD643)
    static let liquidBottom = dynamic("BrewLiquidBottom", light: 0xFF8E0D, dark: 0xFF8E0D)
    static let foam = dynamic("BrewFoam", light: 0xFFF8E1, dark: 0xFFF8E1)
    // A resting button's bezel gray, so only the liquid rising in it changes the install button's look.
    static let vessel = dynamic("BrewVessel", light: 0x000000, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.16)
    static let hoverFill = dynamic("BrewHoverFill", light: 0x000000, lightAlpha: 0.045, dark: 0xFFFFFF, darkAlpha: 0.06)

    // Both variants are built up front; the provider only picks one.
    static func dynamic(
        _ name: String, light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1
    ) -> NSColor {
        let lightColor = srgb(light, alpha: lightAlpha)
        let darkColor = srgb(dark, alpha: darkAlpha)
        return NSColor(name: NSColor.Name(name)) { appearance in
            appearance.isBrewDark ? darkColor : lightColor
        }
    }

    static func srgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension NSAppearance {
    // Vibrant and high-contrast variants map onto the two base appearances.
    nonisolated fileprivate var isBrewDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

#Preview("Color tokens") {
    BrewPreviewPair {
        ColorTokenSheet()
    }
}

private struct ColorTokenSheet: View {
    private let tokens: [(String, Color)] = [
        ("canvas", .brewCanvas), ("surface", .brewSurface), ("surfaceRaised", .brewSurfaceRaised),
        ("hairline", .brewHairline), ("fill", .brewFill), ("textPrimary", .brewTextPrimary),
        ("textSecondary", .brewTextSecondary), ("textTertiary", .brewTextTertiary), ("gold", .brewGold),
        ("goldText", .brewGoldText), ("action", .brewAction), ("onAction", .brewOnAction),
        ("warning", .brewWarning), ("lightbox", .brewLightbox), ("hoverFill", .brewHoverFill),
        ("liquidTop", .brewLiquidTop), ("liquidBottom", .brewLiquidBottom), ("foam", .brewFoam),
        ("vessel", .brewVessel), ("danger", .brewDanger),
    ]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: Theme.Spacing.m)], spacing: Theme.Spacing.m) {
            ForEach(tokens, id: \.0) { name, color in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .fill(color)
                        .frame(height: 44)
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                .strokeBorder(.brewHairline, lineWidth: 1)
                        }
                    Text(name).secondaryText()
                }
            }
        }
        .frame(width: 420)
    }
}
