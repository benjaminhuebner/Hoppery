//
//  GlassDrawing.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import AppKit
import SwiftUI

// MARK: - Picture

/// The beer picture with the top of its foam mirrored above it, so the head can stand higher than the picture
/// reaches. Built once, with the top band cut out of it once: only that band moves (`GlassDrawing`).
///
/// Its amber beer is moved toward the app icon's yellow-to-orange colors when it is built (`grade`).
struct BeerPicture {
    let image: Image
    /// The top of `image`, from its top edge (the mirrored foam) to `GlassDrawing.bandBottom` units into the picture:
    /// the head and the beer's surface, the only part the waves move.
    let band: Image
    /// Height of the whole image (headroom included) relative to its width.
    let aspect: Double
    /// Height of the mirrored foam above the picture, relative to the width.
    let headroom: Double
    /// Height of `band` relative to the width.
    let bandHeight: Double

    /// Nil when the picture isn't in the main bundle (package previews): the glass then draws plain colors.
    static let shared: BeerPicture? = {
        guard let source = NSImage(named: "BeerPanel"),
              let picture = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let width = picture.width
        let height = picture.height
        // The top 50 points of the 300-point picture are foam only; 48 of them are mirrored.
        let extra = Int((Double(width) * 48 / 300).rounded())
        guard let context = CGContext(
            data: nil, width: width, height: height + extra, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(picture, in: frame)
        // Core Graphics counts from the bottom: the mirror image goes above the picture's top edge.
        context.clip(to: CGRect(x: 0, y: height, width: width, height: extra))
        context.translateBy(x: 0, y: CGFloat(2 * height))
        context.scaleBy(x: 1, y: -1)
        context.draw(picture, in: frame)
        grade(context)
        guard let composed = context.makeImage() else { return nil }
        // `CGImage` counts from the top: the band is the mirrored foam plus the picture down to `bandBottom`.
        let bandPixels = min(extra + Int((Double(width) * GlassDrawing.bandBottom / 300).rounded(.up)), height + extra)
        guard let band = composed.cropping(to: CGRect(x: 0, y: 0, width: width, height: bandPixels)) else { return nil }
        return BeerPicture(
            image: Image(decorative: composed, scale: 1),
            band: Image(decorative: band, scale: 1),
            aspect: Double(height + extra) / Double(width),
            headroom: Double(extra) / Double(width),
            bandHeight: Double(bandPixels) / Double(width)
        )
    }()

    /// How far a pixel of the beer moves toward the icon's color for its brightness: less keeps the picture's brown,
    /// more flattens the beer to an orange without depth.
    nonisolated static let gradeStrength: Float = 0.55

    /// The icon's colors by brightness, as compiled: the lower leaf in shade, the lower leaf, the right middle leaf,
    /// the center leaf, the top leaf. When the icon changes, these change with `Color.brewAction` and the liquid.
    nonisolated private static let gradeRamp: [(brightness: Float, color: SIMD3<Float>)] = [
        (0.25, rgb(0xD96A06)), (0.40, rgb(0xFF8E0D)), (0.55, rgb(0xFFA703)), (0.70, rgb(0xFFC61F)), (0.85, rgb(0xFFD973)),
    ]

    nonisolated private static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3<Float>(Float((hex >> 16) & 0xFF), Float((hex >> 8) & 0xFF), Float(hex & 0xFF)) / 255
    }

    /// The beer of `picture`, graded like the panel's (`grade`), for the plain colors that stand in for it.
    nonisolated static func graded(_ color: SIMD3<Float>) -> SIMD3<Float> {
        let high = color.max()
        let saturation = high > 0 ? (high - color.min()) / high : 0
        // Only what has color: the foam, the bubbles' lights and white reflections stay as they are.
        let t = min(max((saturation - 0.18) / 0.27, 0), 1)
        let weight = t * t * (3 - 2 * t) * gradeStrength
        guard weight > 0 else { return color }
        let brightness = 0.299 * color.x + 0.587 * color.y + 0.114 * color.z
        return color + (rampColor(at: brightness) - color) * weight
    }

    nonisolated private static func rampColor(at brightness: Float) -> SIMD3<Float> {
        guard let first = gradeRamp.first, let last = gradeRamp.last else { return .zero }
        if brightness <= first.brightness { return first.color }
        for (lower, upper) in zip(gradeRamp, gradeRamp.dropFirst()) where brightness <= upper.brightness {
            let t = (brightness - lower.brightness) / (upper.brightness - lower.brightness)
            return lower.color + (upper.color - lower.color) * t
        }
        return last.color
    }

    /// Grades every pixel of the context in place (RGBX, 8 bits; about 800,000 pixels, once).
    private static func grade(_ context: CGContext) {
        guard let data = context.data, context.bitsPerPixel == 32 else { return }
        let rowBytes = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: rowBytes * context.height)
        for row in 0..<context.height {
            var offset = row * rowBytes
            for _ in 0..<context.width {
                let color = SIMD3<Float>(Float(pixels[offset]), Float(pixels[offset + 1]), Float(pixels[offset + 2])) / 255
                let result = (graded(color) * SIMD3<Float>(repeating: 255)).rounded(.toNearestOrAwayFromZero)
                pixels[offset] = UInt8(min(max(result.x, 0), 255))
                pixels[offset + 1] = UInt8(min(max(result.y, 0), 255))
                pixels[offset + 2] = UInt8(min(max(result.z, 0), 255))
                offset += 4
            }
        }
    }
}

// MARK: - Glass drawing

/// Where the beer and its head are for a level, a pour and a time, and the drawing. Lengths are in units of a
/// 300-point-wide panel and scale with the panel's width.
nonisolated struct GlassDrawing: Sendable {
    let level: Double
    let pour: Double
    let time: Double
    /// The head and the surface move (strongly while pouring, lightly at rest). False draws the still frame.
    let moves: Bool

    /// How far the picture is pushed down, as a share of the panel's height. Level 0 leaves a fifth of it.
    var drop: Double { (1 - min(max(level, 0), 1)) * 0.8 }

    /// 0 until the last stretch, 1 when the glass is full: there the head grows out of the top of the frame, as in
    /// the picture.
    private var brim: Double {
        let x = min(max((level - 0.86) / 0.14, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The head's upper edge at rest, measured down from the picture's top (the beer's surface is at 64…85), and
    /// how much a pour adds to the head.
    private var headTop: Double { 26 - 54 * brim - 34 * pour * (1 - brim) }

    /// How lively the head and the beer's surface are: 1 while beer pours in, `restActivity` once it has settled, so
    /// a poured beer's head keeps its shape and only breathes.
    private var activity: Double { Self.restActivity + (1 - Self.restActivity) * min(max(pour, 0), 1) }
    private static let restActivity = 0.22

    /// The head's upper edge at `x`: three slow, long waves that are the head's shape and drift over ten to twenty
    /// seconds, plus two quicker ones that only a pour brings up (3 units then, under 1 at rest). The still frame
    /// keeps only the slow shape.
    private func headEdge(at x: Double) -> Double {
        let slow = sin(2 * .pi * x / 236 + 0.31 * time)
            + 0.5 * sin(2 * .pi * x / 141 - 0.43 * time + 1.3)
            + 0.18 * sin(2 * .pi * x / 73 + 0.71 * time + 0.4)
        guard moves else { return headTop - 6 * slow / 1.68 }
        let quick = 0.65 * sin(2 * .pi * x / 97 - 2.4 * time) + 0.35 * sin(2 * .pi * x / 57 + 3.1 * time)
        return headTop - (5 + 3 * activity) * slow / 1.68 - 3 * activity * quick
    }

    /// The band that moves, in units down from the picture's top: the beer's surface is at 64…85, and the band reaches
    /// 30 units under it (plus the 5 units the waves move), so the seam to the still picture lies in the smooth beer.
    static let bandBottom = 120.0
    /// How far the waves move the beer's surface up or down at most, in units.
    private static let sloshAmplitude = 4.5
    /// How far the head's edge reaches above `headTop` at most, in units: the slow waves (8) and the quick ones (3).
    private static let edgeAmplitude = 11.0

    /// How far the beer's surface (and the head standing on it) moves up or down at `x`: the two waves of the liquid
    /// in the Get pill (`LiquidRenderer`) at half their pace, one swing in 2.2 s. Full height only while beer pours
    /// in; at rest about a fifth of it (`activity`).
    private func slosh(at x: Double) -> Double {
        guard moves else { return 0 }
        let omega = 2 * Double.pi * 0.45
        let first = sin(2 * .pi * x / 260 + omega * time)
        let second = 0.4 * sin(2 * .pi * x / 138 - 1.3 * omega * time)
        return Self.sloshAmplitude * activity * (first + second) / 1.4
    }

    private static let foam = Color(red: 244 / 255, green: 233 / 255, blue: 213 / 255)
    /// Stands in for the picture: foam, then the beer from its surface to the bottom, in the picture's colors
    /// graded like the picture (`BeerPicture.graded`).
    private static let body = Gradient(stops: [
        .init(color: foam, location: 0),
        .init(color: foam, location: 0.1),
        .init(color: beer(217, 151, 56), location: 0.14),
        .init(color: beer(193, 118, 30), location: 0.5),
        .init(color: beer(128, 64, 14), location: 1),
    ])

    private static func beer(_ red: Float, _ green: Float, _ blue: Float) -> Color {
        let color = BeerPicture.graded(SIMD3<Float>(red, green, blue) / 255)
        return Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z))
    }

    func draw(in context: inout GraphicsContext, size: CGSize, picture: BeerPicture?) {
        guard size.width > 0, size.height > 0 else { return }
        let unit = size.width / 300
        let top = drop * size.height

        // The head's upper edge, and everything under it.
        var edge = Path()
        var x = 0.0
        while true {
            let point = CGPoint(x: x, y: top + headEdge(at: x / unit) * unit)
            if x == 0 { edge.move(to: point) } else { edge.addLine(to: point) }
            if x >= size.width { break }
            x = min(x + 3, size.width)
        }
        var beer = edge
        beer.addLine(to: CGPoint(x: size.width, y: size.height + 1))
        beer.addLine(to: CGPoint(x: 0, y: size.height + 1))
        beer.closeSubpath()

        // The base: a soft shadow where the head stands in front of the empty glass, and the colors under the picture
        // (seen only without the picture). The shadow is three strokes from wide and faint to narrow, so it fades out
        // with no hard outer edge and needs no blur filter.
        let pictureHeight = size.width * 620 / 300
        let shadowEdge = edge.offsetBy(dx: 0, dy: -1)
        context.stroke(shadowEdge, with: .color(.black.opacity(0.012)), lineWidth: 9 * unit)
        context.stroke(shadowEdge, with: .color(.black.opacity(0.02)), lineWidth: 5 * unit)
        context.stroke(shadowEdge, with: .color(.black.opacity(0.03)), lineWidth: 2.5 * unit)
        context.fill(beer, with: .linearGradient(
            Self.body, startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + pictureHeight)
        ))

        var inside = context
        inside.clip(to: beer)
        if let picture {
            let frame = CGRect(
                x: 0, y: top - picture.headroom * size.width, width: size.width, height: picture.aspect * size.width
            )
            // The whole picture once, still. Only its top band moves.
            inside.draw(context.resolve(picture.image), in: frame)
            if moves {
                let band = context.resolve(picture.band)
                let bandFrame = CGRect(x: 0, y: frame.minY, width: size.width, height: picture.bandHeight * size.width)
                // Each column is redrawn from just above the head's highest point to the band's end, never further
                // than the moved band reaches, so the still picture shows nowhere above the seam.
                let margin = (Self.sloshAmplitude + 0.5) * unit
                let clipTop = max(top + (headTop - Self.edgeAmplitude - 12) * unit, bandFrame.minY + margin)
                let clipBottom = bandFrame.maxY - margin
                if clipBottom > clipTop {
                    // Two-point columns, each moved by the wave at its middle: the steps between neighbours stay
                    // under half a pixel.
                    let column = 2.0
                    var x = 0.0
                    while x < size.width {
                        var strip = inside
                        strip.clip(to: Path(CGRect(x: x, y: clipTop, width: column + 0.5, height: clipBottom - clipTop)))
                        strip.draw(band, in: bandFrame.offsetBy(dx: 0, dy: slosh(at: (x + column / 2) / unit) * unit))
                        x += column
                    }
                }
            }
        }

        // Light on the head's upper edge, so it reads as a soft body and not as a cut: three strokes from wide and
        // faint to narrow and bright, inside the beer only (a blur filter would cost every frame).
        inside.stroke(edge, with: .color(.white.opacity(0.16)), lineWidth: 5 * unit)
        inside.stroke(edge, with: .color(.white.opacity(0.22)), lineWidth: 3 * unit)
        inside.stroke(edge, with: .color(.white.opacity(0.32)), lineWidth: 1.5 * unit)
    }
}
