//
//  Banner.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import BrewCore
import SwiftUI

/// The toast for `HopperyModel.bannerMessage`: a symbol for its kind, at most two lines of text and a close button
/// on Liquid Glass, as wide as the text (220–440 pt). Shown by `.brewBanner()`.
struct BannerView: View {
    private let message: BannerMessage
    private let onDismiss: () -> Void

    init(message: BannerMessage, onDismiss: @escaping () -> Void) {
        self.message = message
        self.onDismiss = onDismiss
    }

    // Two lines no longer fit a capsule: the toast becomes a rounded rectangle.
    @State private var isMultiline = false

    /// The widest the toast gets. `brewBanner()` offers at most this width outside the glass: a flexible frame inside
    /// would make every toast this wide.
    static let maxWidth: CGFloat = 440
    private static let minWidth: CGFloat = 220

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            symbol
                .font(.system(size: 14, weight: .medium))
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(message.text)
                .font(Theme.Typography.body)
                .foregroundStyle(.brewTextPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.size.height > 22
                } action: { isMultiline = $0 }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.brewTextSecondary)
                    .frame(width: 20, height: 20)
                    .contentShape(.circle)
            }
            .buttonStyle(.borderless)
            .help(localized("Dismiss"))
            .accessibilityLabel(localized("Dismiss"))
        }
        .padding(.vertical, 10)
        .padding(.leading, 14)
        .padding(.trailing, Theme.Spacing.s)
        .frame(minWidth: Self.minWidth)
        .fixedSize(horizontal: false, vertical: true)
        .glassEffect(.regular, in: isMultiline
            ? AnyShape(RoundedRectangle(cornerRadius: Theme.Radius.image, style: .continuous))
            : AnyShape(Capsule()))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var symbol: some View {
        switch message.kind {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.brewTextSecondary)
        case .info:
            Image(systemName: "info.circle").foregroundStyle(.brewTextSecondary)
        case .problem:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.brewWarning)
        }
    }
}

extension View {
    /// Shows `HopperyModel.bannerMessage` as a toast at the top center of this view, 12 pt under the toolbar. It
    /// dismisses itself after 4 s (`.done`) or 8 s (the others), never while the pointer is over it. Apply once, to
    /// the detail column.
    public func brewBanner() -> some View {
        modifier(BrewBannerModifier())
    }
}

private struct BrewBannerModifier: ViewModifier {
    @EnvironmentModel private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message = model.bannerMessage {
                    BannerView(message: message) { dismiss(message) }
                        // Before the frame, so hover tracks the glass, not the wider invisible frame.
                        .onHover { isHovering = $0 }
                        .frame(maxWidth: BannerView.maxWidth)
                        .padding(.top, Theme.Spacing.m)
                        .padding(.horizontal, Theme.Spacing.xl)
                        .transition(reduceMotion ? .opacity : .offset(y: -8).combined(with: .opacity))
                        .task(id: message) {
                            try? await Task.sleep(for: .seconds(message.kind == .done ? 4 : 8))
                            while isHovering, !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(1))
                            }
                            guard !Task.isCancelled else { return }
                            dismiss(message)
                        }
                }
            }
            .brewAnimation(Theme.Motion.smooth, value: model.bannerMessage)
            // A toast that goes away under the pointer gets no `onHover(false)`; without this the next one would
            // never close by itself.
            .onChange(of: model.bannerMessage == nil) { _, isGone in
                if isGone { isHovering = false }
            }
    }

    private func dismiss(_ message: BannerMessage) {
        guard model.bannerMessage == message else { return }
        isHovering = false
        model.bannerMessage = nil
    }
}

#Preview("Banner") {
    let model = HopperyModel.preview()
    model.showBanner("Couldn’t load the latest apps. You’re offline.", kind: .problem)
    return BrewPreviewPair(padding: 0) {
        Color.brewCanvas
            .brewBanner()
    }
    .frame(width: 1100, height: 160)
    .environment(model)
}
