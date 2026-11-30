//
//  SourceAvatar.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.10.26.
//

import BrewCore
import SwiftUI

/// A Homebrew tap's picture: the GitHub owner's avatar over a `shippingbox` glyph (shown while loading, on failure and
/// off GitHub), in the app-icon squircle so it lines up with app icons in a list.
public struct SourceAvatar: View {
    private let webURL: URL?
    private let size: CGFloat

    public init(tap: HomebrewTap, size: CGFloat) {
        self.webURL = tap.webURL
        self.size = size
    }

    /// For code that has no `HomebrewTap` at hand; a GitHub `webURL` gives the owner's picture.
    public init(webURL: URL?, size: CGFloat) {
        self.webURL = webURL
        self.size = size
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.icon(for: size), style: .continuous)
        ZStack {
            shape.fill(.brewFill)
            Image(systemName: "shippingbox")
                .font(.system(size: size * 0.45, weight: .regular))
                .foregroundStyle(.brewTextSecondary)
            if let url = Self.avatarURL(webURL: webURL, size: size) {
                RemoteImage(url: url, maxPixelSize: size * 2) { phase in
                    if let image = phase.image {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .transition(.opacity)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.brewHairline, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    /// The GitHub owner's picture at twice `size` pixels.
    private static func avatarURL(webURL: URL?, size: CGFloat) -> URL? {
        guard let web = webURL, web.host()?.lowercased() == "github.com",
              let owner = web.pathComponents.dropFirst().first, !owner.isEmpty else { return nil }
        return URL(string: "https://github.com/\(owner).png?size=\(Int((size * 2).rounded()))")
    }
}

#Preview("Source avatars") {
    BrewPreviewPair {
        HStack(spacing: Theme.Spacing.l) {
            SourceAvatar(webURL: nil, size: 22)
            SourceAvatar(webURL: nil, size: 40)
            SourceAvatar(webURL: nil, size: 72)
        }
    }
    .frame(width: 400, height: 120)
    .environment(HopperyModel.preview())
}
