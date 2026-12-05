//
//  LiquidProgressBar.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import BrewCore
import SwiftUI

/// A thin progress bar that fills with the golden liquid. Indeterminate progress (`value == nil`) shows a slow sheen
/// across the track.
public struct LiquidProgressBar: View {
    private let value: Double?
    private let height: CGFloat = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameter value: progress 0…1, or nil while the amount of work is unknown.
    public init(value: Double?) {
        self.value = value
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.brewFill)
            if let value {
                LiquidFill(level: value, axis: .horizontal)
                    .transition(.opacity)
            } else {
                IndeterminateSheen(isAnimated: !reduceMotion)
                    .transition(.opacity)
            }
        }
        .frame(height: height)
        .clipShape(.capsule)
        .brewAnimation(Theme.Motion.liquid, value: value)
        .accessibilityElement()
        .accessibilityLabel(localized("Progress"))
        .accessibilityValue(value.map(Formatters.percent) ?? String(localized: "In progress", bundle: #bundle))
    }
}

/// A soft band sweeping across the track; with Reduce Motion a static fill.
private struct IndeterminateSheen: View {
    let isAnimated: Bool
    @State private var phase: Double = 0

    var body: some View {
        Capsule()
            .fill(isAnimated ? Color.clear : Color.brewFill)
            .overlay {
                if isAnimated {
                    SheenBand(phase: phase)
                }
            }
            .onAppear {
                guard isAnimated else { return }
                withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

/// A horizontal highlight band at `phase` (0 = off the leading edge, 1 = off the trailing edge).
@Animatable
private struct SheenBand: View {
    var phase: Double

    private static let color = Color.brewLiquidTop
    private static let bandWidth = 0.45

    var body: some View {
        let width = Self.bandWidth
        let center = -width + phase * (1 + 2 * width)
        LinearGradient(
            stops: [
                .init(color: Self.color.opacity(0), location: 0),
                .init(color: Self.color.opacity(0.85), location: 0.5),
                .init(color: Self.color.opacity(0), location: 1),
            ],
            startPoint: UnitPoint(x: center - width / 2, y: 0.5),
            endPoint: UnitPoint(x: center + width / 2, y: 0.5)
        )
    }
}

#Preview("Liquid progress bar") {
    BrewPreviewPair {
        VStack(spacing: Theme.Spacing.l) {
            LiquidProgressBar(value: 0.05)
            LiquidProgressBar(value: 0.42)
            LiquidProgressBar(value: 0.9)
            LiquidProgressBar(value: nil)
        }
        .frame(width: 280)
    }
    .frame(width: 720, height: 180)
}
