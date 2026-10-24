//
//  BubbleField.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.10.26.
//

import SwiftUI

// MARK: - Bubble field

/// Every bubble with its timing, built once from seeded random numbers so they sit in the same places every time.
nonisolated struct BubbleField: Sendable {
    enum Sway: Sendable {
        /// The free bubbles, swaying left and right in two patterns.
        case a, b
        /// The chains, drifting slightly to the right.
        case chain
    }

    struct Bubble: Sendable {
        /// Diameter before scaling, in points.
        var size: Double
        /// Leading edge, in percent of the panel width.
        var left: Double
        var duration: Double
        /// Negative: the animation started this long ago.
        var delay: Double
        var sway: Sway

        /// Bubbles of 3 points or less are drawn as solid sparks.
        var isSpark: Bool { size <= 3 }
    }

    struct Pop: Sendable {
        var left: Double
        /// Distance from the top, in points of the 620-point panel the keyframes were made for.
        var top: Double
        var size: Double
        var duration: Double
        var delay: Double
    }

    let front: [Bubble]
    let back: [Bubble]
    let pops: [Pop]

    static let design = BubbleField()

    /// Draws every value in a fixed order from the seeded generator.
    init() {
        var random = DesignRandom(seed: 7)
        var front: [Bubble] = []
        for x in [17.0, 34, 55, 71, 86] {
            let period = 2.8 + random.next() * 1.4
            for index in 0..<6 {
                let size = 2 + (random.next() * 2).rounded()
                let left = x + random.next() * 0.6
                let duration = period * (1.6 + random.next() * 0.3)
                // A drawn delay is discarded for the chain's even spacing; drawing it keeps the later values.
                _ = random.next()
                let delay = -(Double(index) / 6) * period * 1.7
                front.append(Bubble(size: size, left: left, duration: duration, delay: delay, sway: .chain))
            }
        }
        for (index, size) in [3.0, 4, 4, 5, 5, 6, 6, 7, 8, 9, 11, 13].enumerated() {
            let left = 6 + random.next() * 86
            let duration = 7.6 - size * 0.33 + random.next() * 0.8
            let delay = -random.next() * duration
            front.append(Bubble(size: size, left: left, duration: duration, delay: delay, sway: index % 2 == 1 ? .a : .b))
        }
        var back: [Bubble] = []
        for index in 0..<16 {
            let size = 2 + (random.next() * 4).rounded()
            let left = 4 + random.next() * 90
            let duration = 8 + random.next() * 3
            let delay = -random.next() * duration
            back.append(Bubble(size: size, left: left, duration: duration, delay: delay, sway: index % 2 == 1 ? .b : .a))
        }
        var pops: [Pop] = []
        for _ in 0..<12 {
            let duration = 0.9 + random.next() * 1.6
            let left = 3 + random.next() * 92
            let top = (72 + random.next() * 10).rounded()
            let size = 1 + random.next() * 2.2
            let delay = -random.next() * duration
            pops.append(Pop(left: left, top: top, size: size, duration: duration, delay: delay))
        }
        self.front = front
        self.back = back
        self.pops = pops
    }

    // MARK: Keyframes

    /// Height of the panel the keyframes were made for.
    private static let designHeight = 620.0
    /// Rise at 0, 12.5, … 100 %: slow at the bottom, faster higher up.
    private static let rise: [Double] = [0, 48, 104, 168, 240, 320, 408, 500, 548]
    private static let scale: [Double] = [0.72, 0.76, 0.8, 0.85, 0.9, 0.95, 1.0, 1.06, 1.12]
    private static let swayA: [Double] = [0, 1.5, -1, 2, -1.5, 1.5, -0.5, 1.5, 0.5]
    private static let swayB: [Double] = [0, -1.2, 1, -2, 1.2, -1.5, 1, -1, -0.5]
    private static let swayChain: [Double] = [0, 0.4, 0.8, 1.2, 1.6, 2, 2.4, 2.8, 3]

    // MARK: Drawing

    private static let bubbleGradient = Gradient(stops: [
        .init(color: .white.opacity(0.95), location: 0),
        .init(color: .white.opacity(0.95), location: 0.12),
        .init(color: Color(red: 1, green: 246 / 255, blue: 228 / 255, opacity: 0.42), location: 0.27),
        .init(color: Color(red: 1, green: 236 / 255, blue: 200 / 255, opacity: 0.12), location: 0.52),
        .init(color: Color(red: 1, green: 236 / 255, blue: 200 / 255, opacity: 0), location: 0.70),
    ])
    private static let rim = Color(red: 1, green: 244 / 255, blue: 222 / 255, opacity: 0.55)
    private static let spark = Color(red: 1, green: 249 / 255, blue: 236 / 255, opacity: 0.92)
    private static let sparkGlow = Color(red: 1, green: 240 / 255, blue: 210 / 255, opacity: 0.3)
    private static let popColor = Color(red: 1, green: 249 / 255, blue: 236 / 255, opacity: 0.95)

    /// The back layer's bubbles. The view blurs them and draws them at 55 %.
    func drawBack(in context: inout GraphicsContext, size: CGSize, time: Double) {
        for bubble in back {
            Self.draw(bubble, in: &context, size: size, time: time)
        }
    }

    /// The chains, the free bubbles and the pops under the foam.
    func drawFront(in context: inout GraphicsContext, size: CGSize, time: Double) {
        for bubble in front {
            Self.draw(bubble, in: &context, size: size, time: time)
        }
        for pop in pops {
            Self.draw(pop, in: &context, size: size, time: time)
        }
    }
}
