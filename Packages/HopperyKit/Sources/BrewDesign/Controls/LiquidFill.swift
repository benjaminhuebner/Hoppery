//
//  LiquidFill.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.09.26.
//

import SwiftUI

// MARK: - LiquidFill (shared renderer)

/// The golden liquid that fills the Get pill and progress bars: a gradient body, a scalloped foam head and, while
/// flowing, a gently moving surface with a few rising bubbles.
///
/// It draws into its whole frame; clip it with the vessel shape. `level` animates with the caller's animation. The
/// `TimelineView` that moves the surface runs only while `isFlowing` is true, Reduce Motion is off and the window is
/// active; otherwise the liquid is a still drawing.
struct LiquidFill: View {
    private let level: Double
    private let axis: Axis
    private let isFlowing: Bool
    private let foamSwell: Double
    private let stream: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearsActive) private var appearsActive

    /// - Parameters:
    ///   - foamSwell: 0 = resting foam head; 1 = swollen head (the completion moment).
    ///   - stream: 0…1, a thin stream pouring in from the top (the start of an install).
    init(level: Double, axis: Axis = .vertical, isFlowing: Bool = false, foamSwell: Double = 0, stream: Double = 0) {
        self.level = level
        self.axis = axis
        self.isFlowing = isFlowing
        self.foamSwell = foamSwell
        self.stream = stream
    }

    var body: some View {
        let live = isFlowing && !reduceMotion && appearsActive
        // A paused TimelineView doesn't tick; keeping it in the tree avoids an identity change (and a restarted
        // level animation) when flowing stops at completion.
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !live)) { context in
            LiquidCanvas(
                level: min(max(level, 0), 1),
                foamSwell: reduceMotion ? 0 : foamSwell,
                stream: reduceMotion ? 0 : stream,
                motion: live ? 1 : 0,
                time: context.date.timeIntervalSinceReferenceDate,
                axis: axis
            )
        }
        .animation(Theme.Motion.smooth, value: live)
        .accessibilityHidden(true)
    }
}

/// The drawing. Animatable, so level/foam/stream changes interpolate frame by frame inside one Canvas.
@Animatable
private struct LiquidCanvas: View {
    var level: Double
    var foamSwell: Double
    var stream: Double
    /// 0 = still surface, no bubbles; 1 = moving surface with bubbles. Animated so the surface settles smoothly.
    var motion: Double
    @AnimatableIgnored var time: Double
    @AnimatableIgnored var axis: Axis

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            LiquidRenderer(
                level: level, foamSwell: foamSwell, stream: stream, motion: motion, time: time, axis: axis, size: size
            )
            .draw(in: &context)
        }
    }
}

/// Pure drawing code (no SwiftUI state), shared by the pill and the bar.
struct LiquidRenderer {
    let level: Double
    let foamSwell: Double
    let stream: Double
    let motion: Double
    let time: Double
    let axis: Axis
    let size: CGSize

    // Along and across the fill direction.
    private var length: CGFloat { axis == .vertical ? size.height : size.width }
    private var breadth: CGFloat { axis == .vertical ? size.width : size.height }

    /// Resting foam head thickness: about 12 % of the vessel, 2…4.5 pt.
    private var foam: CGFloat { min(max(length * 0.12, 2), 4.5) }

    /// The head actually drawn: thinner while the glass is nearly empty, thicker while it swells.
    private var head: CGFloat {
        let thickness = axis == .vertical ? foam : min(foam, 3)
        return thickness * CGFloat(min(1, 0.45 + level)) * (1 + 0.7 * CGFloat(foamSwell))
    }

    /// Surface amplitude; the two summed sines stay within 1 pt.
    private var amplitude: CGFloat { 0.7 * motion }

    /// Maps (distance from the fill start, position across) to canvas coordinates.
    private func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
        axis == .vertical ? CGPoint(x: across, y: size.height - along) : CGPoint(x: along, y: across)
    }

    /// Surface height above the base at `across`, for the current time.
    private func surface(at across: CGFloat, base: CGFloat) -> CGFloat {
        guard amplitude > 0.01 else { return base }
        let wavelength = max(breadth * 0.85, 1)
        let omega = 2 * Double.pi * 0.9
        let x = Double(across)
        let first = sin(2 * .pi * x / Double(wavelength) + omega * time)
        let second = 0.4 * sin(2 * .pi * x / (0.53 * Double(wavelength)) - 1.3 * omega * time)
        return base + amplitude * CGFloat(first + second) / 1.4
    }

    /// The foam's soft top edge: low rounded bumps (|sin|) about 7 pt wide, drifting slowly while flowing.
    /// Kept subtle on purpose: at pill size, a deeper texture reads as a perforated line, not foam.
    private func foamTop(at across: CGFloat, surface: CGFloat) -> CGFloat {
        let period: CGFloat = 7
        let bumpHeight = axis == .vertical ? min(0.5, head * 0.16) : 0
        let drift = CGFloat(time * 0.8) * CGFloat(motion)
        let bump = abs(sin(.pi * (across + drift) / period))
        return surface + head - bumpHeight * (1 - bump)
    }

    func draw(in context: inout GraphicsContext) {
        guard length > 0, breadth > 0, level > 0.001 else { return }
        // The liquid stops below the foam head, so a full vessel shows its head at the top.
        let base = CGFloat(level) * (length - head)
        let samples = Array(stride(from: 0, through: breadth, by: 1)) + [breadth]

        // Liquid body
        var body = Path()
        body.move(to: point(0, 0))
        for across in samples { body.addLine(to: point(surface(at: across, base: base), across)) }
        body.addLine(to: point(0, breadth))
        body.closeSubpath()
        let start = axis == .vertical ? CGPoint(x: size.width / 2, y: 0) : CGPoint(x: size.width, y: size.height / 2)
        let end = axis == .vertical ? CGPoint(x: size.width / 2, y: size.height) : CGPoint(x: 0, y: size.height / 2)
        context.fill(body, with: .linearGradient(Color.brewLiquidGradient, startPoint: start, endPoint: end))

        // Rising bubbles inside the liquid
        if motion > 0.01, axis == .vertical, base > 5 {
            drawBubbles(in: &context, liquidHeight: base)
        }

        // Foam head riding the surface: cream at the top, warming into the liquid at its base.
        let foamOpacity = min(1, level / 0.05)
        var band = Path()
        band.move(to: point(max(surface(at: 0, base: base) - 0.6, 0), 0))
        for across in samples {
            band.addLine(to: point(foamTop(at: across, surface: surface(at: across, base: base)), across))
        }
        for across in samples.reversed() {
            band.addLine(to: point(max(surface(at: across, base: base) - 0.6, 0), across))
        }
        band.closeSubpath()
        context.drawLayer { layer in
            layer.opacity = foamOpacity
            layer.fill(band, with: .linearGradient(
                Gradient(stops: [
                    .init(color: .brewFoam, location: 0),
                    .init(color: .brewFoam, location: 0.55),
                    .init(color: LiquidRenderer.foamBase, location: 1),
                ]),
                startPoint: point(base + head, breadth / 2), endPoint: point(base - 0.6, breadth / 2)))
        }

        // The pour stream at the start of an install
        if stream > 0.01, axis == .vertical {
            let bottom = foamTop(at: breadth / 2, surface: surface(at: breadth / 2, base: base))
            if length > bottom {
                let rect = CGRect(x: breadth / 2 - 0.75, y: 0, width: 1.5, height: size.height - bottom)
                context.fill(Path(roundedRect: rect, cornerRadius: 0.75), with: .color(.brewFoam.opacity(0.9 * stream)))
            }
        }
    }

    private func drawBubbles(in context: inout GraphicsContext, liquidHeight: CGFloat) {
        let count = breadth > 90 ? 5 : (breadth > 60 ? 4 : 3)
        var bubbles = Path()
        var faint = Path()
        for index in 0..<count {
            let speed = 8 + 6 * Double(LiquidRenderer.unit(index, 3))
            let offset = Double(LiquidRenderer.unit(index, 4)) * Double(liquidHeight)
            let rise = CGFloat((time * speed + offset).truncatingRemainder(dividingBy: Double(liquidHeight)))
            let across = (0.12 + 0.76 * LiquidRenderer.unit(index, 5)) * breadth
                + 0.8 * CGFloat(sin(2 * time + Double(index)))
            let radius = 0.8 + 0.5 * LiquidRenderer.unit(index, 6)
            // Fade in over the first 2 pt, out within 1.5 pt of the surface.
            let fadeIn = min(1, rise / 2)
            let fadeOut = min(1, max(0, (liquidHeight - rise - 1.5) / 1.5))
            let center = point(rise, across)
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            if fadeIn * fadeOut > 0.6 { bubbles.addEllipse(in: rect) } else { faint.addEllipse(in: rect) }
        }
        context.fill(bubbles, with: .color(.brewFoam.opacity(0.75 * motion)))
        context.fill(faint, with: .color(.brewFoam.opacity(0.35 * motion)))
    }

    /// Where the foam meets the liquid: cream warmed toward `brewLiquidTop`.
    static let foamBase = Color(.sRGB, red: 1, green: 0.882, blue: 0.569, opacity: 1)

    /// A stable pseudo-random value in 0…1 for an index and a channel (no stored state, no per-launch randomness).
    static func unit(_ index: Int, _ channel: Int) -> CGFloat {
        var x = UInt64(truncatingIfNeeded: index &* 7919 &+ channel &* 104_729 &+ 0x9E37_79B9)
        x ^= x >> 33
        x = x &* 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x = x &* 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return CGFloat(x % 10_000) / 10_000
    }
}
