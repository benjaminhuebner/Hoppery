//
//  Colors.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 30.07.26.
//

import AppKit
import SwiftUI

// MARK: - Color tokens

/// Hoppery's color tokens. Every token resolves per appearance (light / dark).
///
/// Text and the accent are the system's (label colors, the app's accent color), so the app follows increased
/// contrast and the accent the user chose. The one action color (`brewAction`), surfaces and the install liquid are
/// Hoppery's own, taken from the app icon's leaves. There is no success color: finished and healthy states show
/// `checkmark.circle.fill` in `brewTextSecondary`.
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
    public static var brewLiquidTop: Color { Color.brewLiquidTop }
    public static var brewLiquidBottom: Color { Color.brewLiquidBottom }
    public static var brewFoam: Color { Color.brewFoam }
    public static var brewDanger: Color { Color.brewDanger }
    public static var brewHoverFill: Color { Color.brewHoverFill }
    public static var brewVessel: Color { Color.brewVessel }
}

extension NSAppearance {
    // Vibrant and high-contrast variants map onto the two base appearances.
    nonisolated fileprivate var isBrewDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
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
