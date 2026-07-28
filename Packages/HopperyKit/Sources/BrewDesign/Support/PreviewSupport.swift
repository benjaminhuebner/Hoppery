//
//  PreviewSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.07.26.
//

import SwiftUI

/// Shows the same content in light and dark side by side on the canvas color. For previews only.
public struct BrewPreviewPair<Content: View>: View {
    private let padding: CGFloat
    private let alignment: Alignment
    private let content: () -> Content

    public init(
        padding: CGFloat = Theme.Spacing.xl, alignment: Alignment = .center, @ViewBuilder content: @escaping () -> Content
    ) {
        self.padding = padding
        self.alignment = alignment
        self.content = content
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                content()
                    .padding(padding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                    .background(Color.brewCanvas)
                    .environment(\.colorScheme, scheme)
            }
        }
    }
}
