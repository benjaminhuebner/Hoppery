//
//  ArtworkView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.07.26.
//

import BrewCore
import SwiftUI

// MARK: - ArtworkView

/// A screenshot, used large: aspect-fill and top-aligned (so the window's title bar stays visible), on a `brewFill`
/// stage while loading. The frame is reserved from the first layout pass and the image crossfades in. Clip it with
/// the container's shape.
///
/// ```swift
/// ArtworkView(url: screenshotURL, aspect: 16.0 / 10)   // sizes itself to the proposed width
/// ArtworkView(url: screenshotURL)                       // fills whatever frame it gets
/// ```
public struct ArtworkView: View {
    private let url: URL?
    private let aspect: CGFloat?
    private let contentMode: ContentMode
    private let maxPixelSize: CGFloat
    private let placeholder: RemoteImagePlaceholder?
    private let zoomsOnHover: Bool

    /// - Parameters:
    ///   - url: nil shows the stage with a photo symbol.
    ///   - aspect: width / height of the frame; nil fills the proposed frame.
    ///   - maxPixelSize: decode size for the longest side.
    ///   - placeholder: a smaller copy shown while this size loads.
    ///   - zoomsOnHover: zoom while the enclosing card is hovered.
    public init(
        url: URL?, aspect: CGFloat? = nil, contentMode: ContentMode = .fill, maxPixelSize: CGFloat = 1600,
        placeholder: RemoteImagePlaceholder? = nil, zoomsOnHover: Bool = true
    ) {
        self.url = url
        self.aspect = aspect
        self.contentMode = contentMode
        self.maxPixelSize = maxPixelSize
        self.placeholder = placeholder
        self.zoomsOnHover = zoomsOnHover
    }

    public var body: some View {
        stage
            .overlay(alignment: contentMode == .fill ? .top : .center) {
                RemoteImage(url: url, maxPixelSize: maxPixelSize, placeholder: placeholder) { phase in
                    ArtworkPhaseView(phase: phase, contentMode: contentMode, zoomsOnHover: zoomsOnHover)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var stage: some View {
        if let aspect {
            Color.brewFill.aspectRatio(aspect, contentMode: .fit)
        } else {
            Color.brewFill
        }
    }
}

private struct ArtworkPhaseView: View {
    let phase: RemoteImagePhase
    let contentMode: ContentMode
    let zoomsOnHover: Bool

    var body: some View {
        switch phase {
        case .success(let image):
            let picture = Image(cached: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: contentMode)
            if zoomsOnHover {
                picture.hoverZoom().transition(.opacity)
            } else {
                picture.transition(.opacity)
            }
        case .empty:
            Color.clear
        case .failure:
            Image(systemName: "photo")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.brewTextTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        }
    }
}

#Preview("Artwork") {
    BrewPreviewPair {
        HStack(spacing: Theme.Spacing.l) {
            ArtworkView(url: URL(string: "https://example.com/loading.png"), aspect: 16.0 / 10)
                .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
            ArtworkView(url: nil, aspect: 16.0 / 10)
                .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
        }
        .frame(width: 420)
    }
    .frame(width: 960, height: 200)
    .environment(HopperyModel.preview())
}
