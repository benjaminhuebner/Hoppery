//
//  GlassDrawing.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import AppKit
import SwiftUI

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

    /// The band that moves, in units down from the picture's top: the beer's surface is at 64…85, and the band reaches
    /// 30 units under it (plus the 5 units the waves move), so the seam to the still picture lies in the smooth beer.
    static let bandBottom = 120.0
    /// How far the waves move the beer's surface up or down at most, in units.
    private static let sloshAmplitude = 4.5
    /// How far the head's edge reaches above `headTop` at most, in units: the slow waves (8) and the quick ones (3).
    private static let edgeAmplitude = 11.0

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
