//
//  PressScale.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.07.26.
//

import SwiftUI

/// Scales its content while pressed (fast down, softer up); no scale with Reduce Motion.
struct PressScale<Content: View>: View {
    let isPressed: Bool
    let scale: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? scale : 1)
            .animation(isPressed ? Theme.Motion.press : Theme.Motion.release, value: isPressed)
    }
}
