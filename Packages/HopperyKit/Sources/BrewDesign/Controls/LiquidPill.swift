//
//  LiquidPill.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import SwiftUI

// MARK: - LiquidPill

/// A capsule "glass" (neutral gray, like a resting button) filled with liquid to `level`, with an optional label
/// drawn in two tones so it reads at every level. Used by the Get pill while installing and for "Update All".
///
/// ```swift
/// LiquidPill(level: Double(done) / Double(total), axis: .horizontal, size: .large) {
///     Text(Formatters.progressCount(done, of: total))
///         .contentTransition(.numericText(value: Double(done)))
/// }
/// ```
public struct LiquidPill<Label: View>: View {
    private let level: Double
    private let axis: Axis
    private let isFlowing: Bool
    private let size: PillSize
    private let foamSwell: Double
    private let stream: Double
    private let label: Label

    /// - Parameters:
    ///   - level: fill level 0…1 (animate it with `Theme.Motion.liquid`).
    ///   - axis: `.vertical` fills like a glass (the Get pill); `.horizontal` fills leading → trailing (labeled
    ///     progress such as "2 of 6", so the label stays readable).
    ///   - isFlowing: moving surface and bubbles while work is running.
    ///   - foamSwell: 0…1 foam swell (completion).
    ///   - stream: 0…1 pour stream (start).
    public init(
        level: Double, axis: Axis = .vertical, isFlowing: Bool = true, size: PillSize = .small,
        foamSwell: Double = 0, stream: Double = 0, @ViewBuilder label: () -> Label
    ) {
        self.level = level
        self.axis = axis
        self.isFlowing = isFlowing
        self.size = size
        self.foamSwell = foamSwell
        self.stream = stream
        self.label = label()
    }

    public var body: some View {
        ZStack {
            // The label color over the empty glass, dark brown where the liquid has passed.
            label
                .foregroundStyle(.brewTextPrimary)
            label
                .foregroundStyle(Color.labelOnLiquid)
                .mask { LevelMask(level: level, axis: axis) }
        }
        .font(size.font)
        .lineLimit(1)
        .padding(.horizontal, size.horizontalPadding)
        .frame(minWidth: size.minWidth, minHeight: size.height, maxHeight: size.height)
        .background {
            ZStack {
                // The empty glass: a neutral bezel, frosted so it also reads on a screenshot banner.
                Capsule().fill(.thinMaterial)
                Capsule().fill(.brewVessel)
                LiquidFill(level: level, axis: axis, isFlowing: isFlowing, foamSwell: foamSwell, stream: stream)
            }
            .clipShape(.capsule)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Formatters.percent(level))
    }
}

private extension Color {
    static let labelOnLiquid = Color(red: 0.141, green: 0.090, blue: 0.039)
}

extension LiquidPill where Label == EmptyView {
    public init(
        level: Double, axis: Axis = .vertical, isFlowing: Bool = true, size: PillSize = .small,
        foamSwell: Double = 0, stream: Double = 0
    ) {
        self.init(level: level, axis: axis, isFlowing: isFlowing, size: size, foamSwell: foamSwell, stream: stream) {
            EmptyView()
        }
    }
}

/// The filled part of a vessel (the bottom, or the leading part, at `level`), to mask two-tone labels.
@Animatable
private struct LevelMask: Shape {
    var level: Double
    @AnimatableIgnored var axis: Axis = .vertical

    nonisolated func path(in rect: CGRect) -> Path {
        let fraction = CGFloat(min(max(level, 0), 1))
        if axis == .horizontal {
            return Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width * fraction, height: rect.height))
        }
        let height = rect.height * fraction
        return Path(CGRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height))
    }
}

#Preview("Liquid") {
    BrewPreviewPair {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.m) {
                ForEach([0.1, 0.35, 0.6, 0.85, 1.0], id: \.self) { level in
                    LiquidPill(level: level, isFlowing: false)
                }
            }
            HStack(spacing: Theme.Spacing.m) {
                LiquidPill(level: 0.45, isFlowing: true)
                LiquidPill(level: 0.7, isFlowing: true, size: .large)
                LiquidPill(level: 1, isFlowing: false, foamSwell: 1)
                LiquidPill(level: 0.12, isFlowing: true, stream: 1)
            }
            LiquidPill(level: 2.0 / 6, axis: .horizontal, isFlowing: true, size: .large) {
                Text("2 of 6")
            }
            .frame(width: 180)
        }
    }
    .frame(width: 900, height: 220)
}
