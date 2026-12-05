//
//  GetButtonFaces.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import SwiftUI

// MARK: - Faces

/// What the pill shows.
enum GetFace: Equatable {
    case get(enabled: Bool)
    case open
    case update
    /// Installed command line tool (or an app without a bundle): the "Installed" mark.
    case installed
    case queued
    /// Working; nil progress = indeterminate.
    case pouring(Double?)
    /// Success: the glass is full, the foam swells.
    case full
    /// Cancel or failure: the liquid runs out.
    case draining

    /// The level a pour starts at: enough liquid for the surface and the foam to show.
    static let startLevel = 0.1

    var isEnabled: Bool {
        switch self {
        case .get(let enabled): enabled
        case .installed, .full, .draining: false
        default: true
        }
    }

    /// Get, Open and Update render as buttons (`NativeGetButton`).
    var isLabel: Bool {
        switch self {
        case .get, .open, .update: true
        default: false
        }
    }

    /// The glyph beside the word on a page.
    var symbolName: String? {
        switch self {
        case .get: "arrow.down"
        case .open: "arrow.up.forward"
        case .update: "arrow.up"
        default: nil
        }
    }

    var isLiquid: Bool {
        switch self {
        case .pouring, .full, .draining: true
        default: false
        }
    }

    /// Level of the liquid for liquid faces.
    var level: Double {
        switch self {
        // Not known yet and "just started" look the same, so the first real value never drops the level.
        case .pouring(let progress?): max(progress, Self.startLevel)
        case .pouring(nil): Self.startLevel
        case .full: 1
        default: 0
        }
    }
}

/// The pill while queued or working (Get, Open and Update are `NativeGetButton`). The queued and liquid faces share
/// one frame, so a change reads as a morph.
struct GetPillFace: View {
    let face: GetFace
    let size: PillSize
    var pourIntro = false

    var body: some View {
        ZStack {
            if face.isLiquid {
                LiquidGetFace(face: face, size: size, rises: pourIntro)
                    .transition(.opacity)
            } else {
                QueuedFace(size: size)
                    .transition(.opacity)
            }
        }
        .contentShape(.capsule)
    }
}

/// Waiting for its turn: a thin outline with "Waiting"; hover offers Cancel.
private struct QueuedFace: View {
    let size: PillSize
    @State private var isHovered = false

    var body: some View {
        ZStack {
            Text("Waiting", bundle: #bundle).opacity(isHovered ? 0 : 1)
            Text("Cancel", bundle: #bundle).opacity(isHovered ? 1 : 0)
        }
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(isHovered ? Color.brewTextPrimary : Color.brewTextSecondary)
        .padding(.horizontal, 10)
        .frame(minWidth: size.minWidth, minHeight: size.height, maxHeight: size.height)
        .background {
            Capsule(style: .circular).strokeBorder(Color.brewTextSecondary.opacity(isHovered ? 0.7 : 0.45), lineWidth: 1)
        }
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) { isHovered = hovering }
        }
    }
}

/// The liquid pill while working, completing or draining: the percent in its middle, and on hover a stop glyph
/// beside it.
private struct LiquidGetFace: View {
    let face: GetFace
    let size: PillSize
    /// Rise from empty: the pill turned into liquid on screen (not when scrolled into view).
    let rises: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var hasRisen = false
    @State private var stream: Double = 0
    @State private var swell: Double = 0

    var body: some View {
        let level = rises && !hasRisen ? 0 : face.level
        LiquidPill(
            level: level,
            isFlowing: isFlowing,
            size: size,
            foamSwell: swell,
            stream: stream
        ) {
            HStack(spacing: 5) {
                // Hover adds the stop square; the percent stays (the pointer is often still on the pill right
                // after Get was clicked).
                if isHovered, case .pouring = face {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .frame(width: size.stopSide, height: size.stopSide)
                        .transition(.opacity)
                }
                if case .pouring(let progress?) = face {
                    Text(Formatters.percent(progress))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: progress))
                        .transition(.opacity)
                }
            }
        }
        .onHover { hovering in
            withAnimation(Theme.Motion.hover) { isHovered = hovering }
        }
        .task { await pourIn() }
        .onChange(of: face == .full) { _, isFull in
            guard isFull, !reduceMotion else { return }
            Task { await swellOnce() }
        }
    }

    private var isFlowing: Bool {
        if case .pouring = face { return true }
        return false
    }

    /// The first 0.3 s: a thin stream pours in and the level starts rising.
    private func pourIn() async {
        guard rises, !hasRisen else { return }
        if reduceMotion {
            withAnimation(Theme.Motion.crossfade) { hasRisen = true }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) { stream = 1 }
        withAnimation(Theme.Motion.liquid) { hasRisen = true }
        try? await Task.sleep(for: .milliseconds(300))
        withAnimation(.easeIn(duration: 0.2)) { stream = 0 }
    }

    /// Completion: the foam head swells once and settles.
    private func swellOnce() async {
        withAnimation(.easeOut(duration: 0.18)) { swell = 1 }
        try? await Task.sleep(for: .milliseconds(180))
        withAnimation(.smooth(duration: 0.4)) { swell = 0.3 }
    }
}

/// An installed command line tool (nothing to open): "Installed" in quiet text where the pill would be, in the pill's
/// footprint, so a column of buttons stays aligned. Not a button.
struct InstalledMark: View {
    let size: PillSize

    var body: some View {
        Text("Installed", bundle: #bundle)
            .font(.system(size: size == .small ? 12 : 13, weight: .medium))
            .foregroundStyle(Color.brewTextSecondary)
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: size.minWidth, minHeight: size.height, maxHeight: size.height)
    }
}

struct GetPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressScale(isPressed: configuration.isPressed, scale: 0.97) {
            configuration.label
        }
    }
}

/// Get / Open / Update as native macOS buttons. Get and Update are the action color with the dark label from
/// `ActionLabelStyle`; Open is a bordered capsule.
struct NativeGetButton: View {
    let face: GetFace
    let size: PillSize
    let action: () -> Void

    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let button = Button(action: action) {
            PixelCentered(minWidth: size.labelMinWidth, scale: displayScale) {
                HStack(spacing: 5) {
                    if size == .large, let symbol = face.symbolName {
                        Image(systemName: symbol)
                            .font(.system(size: 12, weight: .bold))
                    }
                    Text(title)
                }
            }
            .font(size.font)
            .lineLimit(1)
            .frame(minHeight: size.labelMinHeight)
            .foregroundStyle(labelStyle)
        }
        .disabled(!face.isEnabled)
        .buttonBorderShape(.capsule)
        .controlSize(size == .large ? .large : .regular)

        switch face {
        case .update, .get:
            button.buttonStyle(.borderedProminent).tint(.brewAction)
        default:
            button.buttonStyle(.bordered)
        }
    }

    private var labelStyle: AnyShapeStyle {
        switch face {
        case .get(let enabled):
            ActionLabelStyle(isEnabled: enabled, appearsActive: appearsActive).style
        case .update:
            ActionLabelStyle(isEnabled: true, appearsActive: appearsActive).style
        default:
            AnyShapeStyle(.primary)
        }
    }

    private var title: String {
        switch face {
        case .open: String(localized: "Open", bundle: #bundle)
        case .update: String(localized: "Update", bundle: #bundle)
        default: String(localized: "Get", bundle: #bundle, comment: "The button that installs an app.")
        }
    }
}

/// Centers its content in at least `minWidth`, on a whole pixel.
///
/// `frame(minWidth:)` can center on a half pixel, which is drawn a pixel left or right depending on where the pill
/// stands in the window, so its picture (`PillStandIn`) wouldn't match. The offset is rounded down instead.
struct PixelCentered: Layout {
    var minWidth: CGFloat
    /// Pixels per point.
    var scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return CGSize(width: minWidth, height: 0) }
        let size = content.sizeThatFits(proposal)
        return CGSize(width: max(size.width, minWidth), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        let size = content.sizeThatFits(ProposedViewSize(bounds.size))
        let pixels = max(scale, 1)
        // A little more than the exact half, so an offset that is a whole pixel stays that pixel.
        let offset = (max(bounds.width - size.width, 0) / 2 * pixels + 0.01).rounded(.down) / pixels
        content.place(
            at: CGPoint(x: bounds.minX + offset, y: bounds.minY), anchor: .topLeading,
            proposal: ProposedViewSize(width: size.width, height: bounds.height))
    }
}

/// `.help(text)` only when `text` isn't empty: each tooltip adds a tracking area hit-tested on every scrolled frame.
struct OptionalHelp: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        if text.isEmpty {
            content
        } else {
            content.help(text)
        }
    }
}

// MARK: - Completion bubbles

/// Bubbles that rise above a pill and fade. Exists only while playing: add it when an install succeeds and remove it
/// after `CompletionBubbles.duration`.
struct CompletionBubbles: View {
    static let duration: TimeInterval = 0.7
    static let height: CGFloat = 26
    private static let count = 6

    let start: Date

    var body: some View {
        TimelineView(.animation) { context in
            Canvas { canvas, size in
                let elapsed = context.date.timeIntervalSince(start)
                for index in 0..<Self.count {
                    let delay = 0.12 * Double(LiquidRenderer.unit(index, 7))
                    let local = (elapsed - delay) / (Self.duration - 0.15)
                    guard local > 0, local < 1 else { continue }
                    let eased = 1 - pow(1 - local, 2.2)
                    let rise = (14 + 10 * LiquidRenderer.unit(index, 8)) * CGFloat(eased)
                    let drift = (LiquidRenderer.unit(index, 9) - 0.5) * 8 * CGFloat(local)
                    let x = size.width * (0.18 + 0.64 * LiquidRenderer.unit(index, 10)) + drift
                    let y = size.height - rise
                    let radius = (1.6 + 1.4 * LiquidRenderer.unit(index, 11)) * CGFloat(0.7 + 0.3 * local)
                    let opacity = local < 0.15 ? local / 0.15 : 1 - pow(local, 2)
                    let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    canvas.fill(Path(ellipseIn: rect), with: .color(.brewFoam.opacity(opacity)))
                    canvas.stroke(Path(ellipseIn: rect), with: .color(.brewLiquidBottom.opacity(0.75 * opacity)), lineWidth: 1)
                }
            }
        }
        .frame(height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Previews

#Preview("Get pill faces") {
    let faces: [(String, GetFace)] = [
        ("Get", .get(enabled: true)),
        ("Missing manager", .get(enabled: false)),
        ("Waiting", .queued),
        ("Indeterminate", .pouring(nil)),
        ("35 %", .pouring(0.35)),
        ("80 %", .pouring(0.8)),
        ("Full", .full),
        ("Open", .open),
        ("Update", .update),
    ]
    return BrewPreviewPair {
        Grid(alignment: .leading, horizontalSpacing: Theme.Spacing.l, verticalSpacing: Theme.Spacing.s) {
            ForEach(faces, id: \.0) { name, face in
                GridRow {
                    Text(name).secondaryText()
                    if face.isLabel {
                        NativeGetButton(face: face, size: .small) {}
                        NativeGetButton(face: face, size: .large) {}
                    } else {
                        GetPillFace(face: face, size: .small)
                        GetPillFace(face: face, size: .large)
                    }
                }
            }
        }
    }
    .frame(width: 760, height: 420)
}

