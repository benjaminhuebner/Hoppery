//
//  WindowBackground.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.07.26.
//

import SwiftUI

/// The window background: the canvas color. Put it behind page content once (the detail column), not per page.
public struct BrewWindowBackground: View {
    public init() {}

    public var body: some View {
        Color.brewCanvas
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
