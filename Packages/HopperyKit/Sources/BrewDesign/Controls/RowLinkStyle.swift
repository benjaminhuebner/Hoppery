//
//  RowLinkStyle.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 24.07.26.
//

import AppKit
import SwiftUI

/// The style of a link that is a whole list row (`AppListRow`): like `.plain`, the label dimmed while pressed.
///
/// It isn't `.plain` because every new system button makes SwiftUI rebuild the window's focus state
/// (`NSHostingView.updateFocusStore`), which doubled the cost of each row that scrolls into view. A row can't take
/// keyboard focus anyway unless keyboard navigation is on; then the link is the system's plain button.
///
/// ```swift
/// NavigationLink(value: app.id) { label }
///     .rowLinkStyle()
/// ```
public struct RowLinkStyle: PrimitiveButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        // Only with keyboard navigation (System Settings → Keyboard) can a button take the focus on a Mac.
        if NSApplication.shared.isFullKeyboardAccessEnabled {
            Button(configuration)
                .buttonStyle(.plain)
        } else {
            RowLinkBody(configuration: configuration)
        }
    }
}

extension View {
    /// The style of a link that is a whole list row or card (`RowLinkStyle`).
    public func rowLinkStyle() -> some View {
        buttonStyle(RowLinkStyle())
    }
}

private struct RowLinkBody: View {
    let configuration: PrimitiveButtonStyleConfiguration

    @GestureState private var isPressed = false

    /// How far the pointer may move between press and release for it to still be a click.
    private static let slack: CGFloat = 24

    var body: some View {
        configuration.label
            .opacity(isPressed ? 0.55 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressed) { value, isPressed, _ in isPressed = Self.isClick(value) }
                    .onEnded { value in
                        if Self.isClick(value) { configuration.trigger() }
                    }
            )
            // One element named by the label's texts, as the system's button is; otherwise the trait and the
            // action go to every text of the label and the link has no name.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { configuration.trigger() }
    }

    private static func isClick(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) <= slack && abs(value.translation.height) <= slack
    }
}
