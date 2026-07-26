//
//  RemoteImage.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.07.26.
//

import AppKit
import BrewCore
import SwiftUI

public enum RemoteImagePhase {
    case empty
    case success(NSImage)
    /// No URL, the download failed, or the data isn't an image.
    case failure

    public var image: NSImage? {
        if case .success(let image) = self { return image }
        return nil
    }
}

/// An image from the web (screenshots, artwork) loaded through `ArtworkService.imageData(at:)` and cached in
/// `ImageCache`. Most screens want `ArtworkView`, which adds the placeholder stage, crossfade and clipping.
///
/// ```swift
/// RemoteImage(url: url, maxPixelSize: 1200) { phase in
///     if let image = phase.image { Image(nsImage: image).resizable().scaledToFit() }
/// }
/// ```
public struct RemoteImage<Content: View>: View {
    private let url: URL?
    private let maxPixelSize: CGFloat
    private let placeholder: RemoteImagePlaceholder?
    private let content: (RemoteImagePhase) -> Content

    @EnvironmentModel private var model
    @State private var loaded: LoadedImage?

    /// - Parameters:
    ///   - url: nil renders the `.failure` phase.
    ///   - maxPixelSize: downsample so the longest side is at most this many pixels.
    ///   - placeholder: a smaller copy that may be in the cache already (the thumbnail of a screenshot opened large),
    ///     shown instead of the loading phase until the image itself is ready.
    public init(url: URL?, maxPixelSize: CGFloat, placeholder: RemoteImagePlaceholder? = nil,
                @ViewBuilder content: @escaping (RemoteImagePhase) -> Content) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.placeholder = placeholder
        self.content = content
    }

    public var body: some View {
        content(phase)
            .task(id: url) { await load() }
    }

    private var cacheKey: String? {
        url.map { RemoteImageKey.key(for: $0, maxPixelSize: maxPixelSize) }
    }

    private var phase: RemoteImagePhase {
        guard let url, let key = cacheKey else { return .failure }
        if let loaded, loaded.url == url { return loaded.image.map(RemoteImagePhase.success) ?? .failure }
        if let cached = ImageCache.shared.image(forKey: key) { return .success(cached) }
        if ImageCache.shared.hasRecentFailure(forKey: key) { return .failure }
        if let placeholder,
           let small = ImageCache.shared.image(forKey: RemoteImageKey.key(for: placeholder.url, maxPixelSize: placeholder.maxPixelSize)) {
            return .success(small)
        }
        return .empty
    }

    private func load() async {
        guard let url, let key = cacheKey else { return }
        if loaded?.url == url { return }
        if let cached = ImageCache.shared.image(forKey: key) {
            loaded = LoadedImage(url: url, image: cached)
            return
        }
        let artwork = model.services.artwork
        let start = ContinuousClock.now
        let image = await ImageCache.shared.image(forKey: key, maxPixelSize: maxPixelSize) {
            await artwork.imageData(at: url)
        }
        guard !Task.isCancelled else { return }
        withArrival(since: start) {
            loaded = LoadedImage(url: url, image: image)
        }
    }
}

private struct LoadedImage {
    let url: URL
    let image: NSImage?
}

/// A smaller copy of an image, by the address and size it was loaded with (`RemoteImage(placeholder:)`).
public struct RemoteImagePlaceholder: Hashable, Sendable {
    public var url: URL
    public var maxPixelSize: CGFloat

    public init(url: URL, maxPixelSize: CGFloat) {
        self.url = url
        self.maxPixelSize = maxPixelSize
    }
}

private enum RemoteImageKey {
    static func key(for url: URL, maxPixelSize: CGFloat) -> String {
        "image|\(url.absoluteString)|\(Int(maxPixelSize))"
    }
}

extension ImageCache {
    /// The image at `url` as `RemoteImage` caches it for `maxPixelSize`, when it's in the cache.
    public func cachedImage(_ url: URL, maxPixelSize: CGFloat) -> NSImage? {
        image(forKey: RemoteImageKey.key(for: url, maxPixelSize: maxPixelSize))
    }

    /// Decodes the image at `url` into the cache ahead of time, so a view that shows it at the same
    /// `maxPixelSize` appears with its image instead of its loading stage. Does nothing when it's cached already.
    public func preload(_ url: URL, maxPixelSize: CGFloat, artwork: any ArtworkService) async {
        let key = RemoteImageKey.key(for: url, maxPixelSize: maxPixelSize)
        guard image(forKey: key) == nil else { return }
        _ = await image(forKey: key, maxPixelSize: maxPixelSize) { await artwork.imageData(at: url) }
    }
}
