//
//  ImageCache.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.07.26.
//

import AppKit
import ImageIO
import SwiftUI

/// In-memory cache of decoded images shared by `AppIconView`, `RemoteImage` and `ArtworkView`.
///
/// Loads are de-duplicated per key, decoded and downsampled off the main actor, and failures are remembered for a
/// few minutes so scrolling doesn't retry missing artwork. (`ArtworkService` caches the raw bytes.)
@MainActor
public final class ImageCache {
    public static let shared = ImageCache()

    private let images = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private var failures: [String: Date] = [:]
    private let failureLifetime: TimeInterval = 300

    private init() {
        images.countLimit = 600
        images.totalCostLimit = 160 * 1024 * 1024
    }

    /// The cached image for `key`, if any. Cheap; safe to call from `body`.
    public func image(forKey key: String) -> NSImage? {
        images.object(forKey: key as NSString)
    }

    func insert(_ image: NSImage, forKey key: String) {
        let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
        images.setObject(image, forKey: key as NSString, cost: max(pixels * 4, 1))
        failures[key] = nil
    }

    /// Clears everything, including remembered failures.
    public func removeAll() {
        images.removeAllObjects()
        failures.removeAll()
    }

    /// Whether loading `key` failed recently, so the caller shows its fallback right away.
    func hasRecentFailure(forKey key: String) -> Bool {
        guard let date = failures[key] else { return false }
        if Date.now.timeIntervalSince(date) < failureLifetime { return true }
        failures[key] = nil
        return false
    }

    /// Returns the cached image or loads it once: `load` fetches the bytes; decoding and downsampling to
    /// `maxPixelSize` (longest side, in pixels) happen off the main actor. Returns nil when there is no image.
    ///
    /// Concurrent callers with the same key share one load. Cancelling the calling task doesn't cancel the shared
    /// load, so the result still lands in the cache.
    public func image(
        forKey key: String,
        maxPixelSize: CGFloat? = nil,
        load: @escaping @Sendable () async -> Data?
    ) async -> NSImage? {
        await cachedLoad(forKey: key) {
            guard let data = await load() else { return nil }
            return await Self.decode(data, maxPixelSize: maxPixelSize)
        }
    }

    /// Like `image(forKey:maxPixelSize:load:)` for app icons: an icon whose artwork fills its whole frame (a plain
    /// square, or a shape drawn edge to edge) is put on the macOS icon grid, so it sits at the same size as the
    /// icons around it. Icons that already keep the grid's margin are returned as they are.
    func icon(
        forKey key: String,
        maxPixelSize: CGFloat? = nil,
        load: @escaping @Sendable () async -> Data?
    ) async -> NSImage? {
        await cachedLoad(forKey: key) {
            guard let data = await load(), let decoded = await Self.decode(data, maxPixelSize: maxPixelSize) else { return nil }
            return await Self.fittedToIconGrid(decoded)
        }
    }

    private func cachedLoad(forKey key: String, produce: @escaping @Sendable () async -> Decoded?) async -> NSImage? {
        if let cached = image(forKey: key) { return cached }
        if hasRecentFailure(forKey: key) { return nil }
        if let running = inFlight[key] { return await running.value }

        let task = Task<NSImage?, Never> {
            guard let decoded = await produce() else { return nil }
            let image = NSImage(cgImage: decoded.image, size: decoded.pointSize)
            Self.remember(decoded.image, of: image)
            return image
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result {
            insert(result, forKey: key)
        } else {
            failures[key] = .now
        }
        return result
    }

    // MARK: Pixels

    /// The decoded pixels a cached image was made from; nil for an image that didn't come from this cache. Views draw
    /// these (`Image(cached:)`): handed an `NSImage`, SwiftUI makes a `CGImage` again for every view that shows it,
    /// which is costly in a scrolling list.
    public static func pixels(of image: NSImage) -> CGImage? {
        (objc_getAssociatedObject(image, pixelsKey) as? PixelBox)?.image
    }

    private static func remember(_ pixels: CGImage, of image: NSImage) {
        objc_setAssociatedObject(image, pixelsKey, PixelBox(image: pixels), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    // The associated object's key: any stable address.
    private static let pixelsKey = UnsafeRawPointer(UnsafeMutablePointer<UInt8>.allocate(capacity: 1))

    private final class PixelBox {
        let image: CGImage
        init(image: CGImage) { self.image = image }
    }

    // MARK: Decoding (off the main actor)

    private struct Decoded: @unchecked Sendable {
        let image: CGImage
        let pointSize: NSSize
    }

    @concurrent
    private nonisolated static func decode(_ data: Data, maxPixelSize: CGFloat?) async -> Decoded? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        // ICNS and multi-resolution TIFFs hold several sizes; use the largest representation.
        var bestIndex = 0
        var bestWidth = 0
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            if width > bestWidth { bestWidth = width; bestIndex = index }
        }

        let image: CGImage?
        if let maxPixelSize, maxPixelSize > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize.rounded(.up)),
                kCGImageSourceShouldCacheImmediately: true,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, bestIndex, options as CFDictionary)
        } else {
            let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
            image = CGImageSourceCreateImageAtIndex(source, bestIndex, options as CFDictionary)
        }
        guard let image, image.width > 0, image.height > 0 else { return nil }
        // Points at 2x; views resize images anyway, this only keeps NSImage's metadata sensible.
        return Decoded(image: image, pointSize: NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2))
    }

    /// Puts edge-to-edge artwork on the macOS icon grid (see `icon(forKey:maxPixelSize:load:)`).
    ///
    /// macOS icons leave about 10 % of the frame empty on every side. Artwork that is opaque at the middle of all
    /// four edges ignores that margin: a square (opaque corners too) is scaled to the grid's 80.5 % and clipped to
    /// the icon squircle; any other edge-to-edge shape (a circle, an already rounded square) is only scaled.
    @concurrent
    private nonisolated static func fittedToIconGrid(_ decoded: Decoded) async -> Decoded {
        let image = decoded.image
        let side = max(image.width, image.height)
        guard side >= 16, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return decoded }
        let full = CGRect(x: 0, y: 0, width: side, height: side)
        let fitted = CGRect(
            x: CGFloat(side - image.width) / 2, y: CGFloat(side - image.height) / 2,
            width: CGFloat(image.width), height: CGFloat(image.height)
        )
        context.draw(image, in: fitted)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return decoded }

        func isOpaque(_ x: Double, _ y: Double) -> Bool {
            let column = min(max(Int(x * Double(side)), 0), side - 1)
            let row = min(max(Int(y * Double(side)), 0), side - 1)
            return pixels[(row * side + column) * 4 + 3] > 235
        }
        let edges = [(0.5, 0.03), (0.5, 0.97), (0.03, 0.5), (0.97, 0.5)].allSatisfy { isOpaque($0.0, $0.1) }
        guard edges else { return decoded }
        let corners = [(0.03, 0.03), (0.97, 0.03), (0.03, 0.97), (0.97, 0.97)].allSatisfy { isOpaque($0.0, $0.1) }

        context.clear(full)
        // A square takes the icon body's size; a round or rounded shape reads smaller, so it gets a little more.
        let scale: CGFloat = corners ? Theme.IconSize.gridScale : 0.86
        let inner = full.insetBy(dx: CGFloat(side) * (1 - scale) / 2, dy: CGFloat(side) * (1 - scale) / 2)
        if corners {
            let radius = Theme.Radius.icon(for: inner.width)
            context.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
        }
        context.interpolationQuality = .high
        let target = CGRect(
            x: inner.minX + fitted.minX * scale, y: inner.minY + fitted.minY * scale,
            width: fitted.width * scale, height: fitted.height * scale
        )
        context.draw(image, in: target)
        guard let output = context.makeImage() else { return decoded }
        return Decoded(image: output, pointSize: NSSize(width: CGFloat(side) / 2, height: CGFloat(side) / 2))
    }
}

extension Image {
    /// A picture from `ImageCache`, drawn from its decoded pixels as they are (`ImageCache.pixels(of:)`); any other
    /// image as SwiftUI draws an `NSImage`.
    public init(cached image: NSImage) {
        if let pixels = ImageCache.pixels(of: image), image.size.width > 0 {
            self.init(decorative: pixels, scale: max(CGFloat(pixels.width) / image.size.width, 1))
        } else {
            self.init(nsImage: image)
        }
    }
}

/// The pixels of images that stay the same while Hoppery runs, made once per image and size (`Image(fixed:side:)`).
@MainActor
private enum FixedPixels {
    private struct Key: Hashable {
        let image: ObjectIdentifier
        let side: Int
    }

    private static var pixels: [Key: CGImage] = [:]

    static func pixels(of image: NSImage, side: CGFloat) -> CGImage? {
        // Twice the points, as the icons are decoded: sharp on a Retina screen whatever display the row is on.
        let pixelSide = max(Int((side * 2).rounded(.up)), 1)
        let key = Key(image: ObjectIdentifier(image), side: pixelSide)
        if let known = pixels[key] { return known }
        var rect = CGRect(x: 0, y: 0, width: pixelSide, height: pixelSide)
        guard let made = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        pixels[key] = made
        return made
    }
}

extension Image {
    /// An image that never changes while Hoppery runs and that many rows show (a generic icon, a source's logo), for
    /// drawing about `side` points large. Its pixels are made once per image and size instead of once per row that
    /// comes into view. Keep the image alive (a `static let`): it is known by its identity.
    @MainActor
    public init(fixed image: NSImage, side: CGFloat) {
        if let pixels = FixedPixels.pixels(of: image, side: side) {
            self.init(decorative: pixels, scale: 1)
        } else {
            self.init(nsImage: image)
        }
    }
}
