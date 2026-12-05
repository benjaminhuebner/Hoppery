//
//  ProductBanner.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 06.09.26.
//

import BrewCore
import BrewDesign
import CoreGraphics
import ImageIO
import SwiftUI

/// A real screenshot as a large banner, faded in once decoded and known to be a calm window picture. Store art (a
/// headline set in), portrait, tiny and mostly blank (`BannerEmptiness`) candidates go to `onSkip`; with none left
/// the page falls back to the plain header. A click opens the screenshot viewer.
struct ProductBanner: View {
    let appName: String
    /// The candidates still in play: the first is shown (or being checked).
    let candidates: [URL]
    /// The candidate already checked before the page showed: it shows at once, without a second check.
    var verified: URL? = nil
    /// The first candidate turned out unusable (portrait, too small, broken, a headline set into it, mostly empty).
    let onSkip: (URL) -> Void
    let onOpen: (URL) -> Void

    /// The banner's width, read when a candidate is checked; kept out of SwiftUI's state so resizing the window
    /// doesn't re-render the banner.
    @State private var width = BannerWidth()

    static let height: CGFloat = 300
    /// Sharp on a wide Retina window without decoding a 5K original.
    static let maxPixelSize: CGFloat = 2200
    /// The banner's width in the default 1240 pt window (content 930 pt), for a check made before the page is laid out.
    static let defaultWidth: CGFloat = 930

    var body: some View {
        let url = candidates.first
        Button {
            if let url { onOpen(url) }
        } label: {
            Color.brewFill
                .overlay {
                    if let url {
                        BannerImage(url: url, isVerified: url == verified, width: width) { onSkip(url) }
                            // A fresh view per candidate, so a cached failure of the next one is noticed too.
                            .id(url)
                    }
                }
                .frame(height: Self.height)
                .frame(maxWidth: .infinity)
                .clipShape(.rect(cornerRadius: Theme.Radius.hero, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
                        .strokeBorder(Color.brewHairline, lineWidth: 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.zoomIn)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width.value = $0 }
        .accessibilityLabel(localized("Screenshot of \(appName)"))
        .accessibilityHint(localized("Opens a larger view"))
    }

    /// Landscape (a cropped portrait shot is a sliver of its middle) and large enough not to look soft.
    static func isUsable(_ size: CGSize) -> Bool {
        guard size.height > 0 else { return false }
        let aspect = size.width / size.height
        // `NSImage.size` is in points at 2x: 450 pt = 900 px.
        return aspect >= 1.25 && aspect <= 2.6 && size.width >= 450
    }

    /// The share of a picture's height the banner shows at `width` pt: aspect-fill and top-aligned in the 300 pt
    /// frame, so a 16:10 screenshot in the default window shows its top half. 0 means the default width.
    static func visibleShare(of size: CGSize, width: CGFloat) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let bannerWidth = width > 0 ? width : defaultWidth
        let scaledHeight = bannerWidth * size.height / size.width
        return min(1, height / scaledHeight)
    }

    /// Whether the picture at `url` would be a calm window picture in the banner at `width` pt (0: the default
    /// width): its visible band isn't mostly empty. Nil when it couldn't be read.
    static func hasContent(at url: URL, size: CGSize, width: CGFloat, artwork: any ArtworkService) async -> Bool? {
        guard let data = await artwork.imageData(at: url) else { return nil }
        let empty = await BannerEmptiness.isMostlyEmpty(data, visibleShare: visibleShare(of: size, width: width))
        return empty.map { !$0 }
    }
}

/// The banner's width, written by the banner's geometry and read by a check; not observed.
final class BannerWidth {
    var value: CGFloat = 0
}

/// One candidate: loads, checks for a headline (memoized per address, so a banner chosen before the page showed
/// answers at once) and for an empty band, and only then fades in. Until then the 300 pt `brewFill` stage holds its
/// place.
private struct BannerImage: View {
    let url: URL
    let width: BannerWidth
    let onUnusable: () -> Void

    @EnvironmentModel private var model
    /// Whether the picture is a clean window (no headline, not mostly empty). Nil while it's being checked.
    @State private var isClean: Bool?

    init(url: URL, isVerified: Bool, width: BannerWidth, onUnusable: @escaping () -> Void) {
        self.url = url
        self.width = width
        self.onUnusable = onUnusable
        _isClean = State(initialValue: isVerified ? true : nil)
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
    }

    var body: some View {
        RemoteImage(url: url, maxPixelSize: ProductBanner.maxPixelSize) { phase in
            switch phase {
            case .success(let image) where ProductBanner.isUsable(image.size):
                Color.clear
                    .overlay(alignment: .top) {
                        if isClean == true {
                            picture(image)
                                .transition(.opacity)
                        }
                    }
                    .clipped()
                    .task(id: url) { await check(size: image.size) }
            case .empty:
                Color.clear
            case .success, .failure:
                Color.clear
                    .onAppear(perform: onUnusable)
            }
        }
    }

    private func check(size: CGSize) async {
        guard isClean == nil else { return }
        let artwork = model.services.artwork
        let hasHeadline = await ImageMetrics.hasHeadline(at: url, artwork: artwork)
        guard !Task.isCancelled else { return }
        // A screenshot whose text couldn't be read isn't shown either: never store art by default.
        var isClean = hasHeadline == false
        if isClean {
            isClean = await ProductBanner.hasContent(at: url, size: size, width: width.value, artwork: artwork) == true
            guard !Task.isCancelled else { return }
        }
        if isClean {
            withBrewAnimation(Theme.Motion.fade) { self.isClean = true }
        } else {
            self.isClean = false
            onUnusable()
        }
    }
}

// MARK: - Empty band

/// Whether the banner's band of a screenshot is mostly empty (one flat color with a little interface at its edge),
/// which reads as broken: by the share of flat cells or one long run of blank rows. A dominant color's share alone
/// isn't enough: light windows with content are mostly one color too.
nonisolated enum BannerEmptiness {
    private static let sampleWidth = 96
    private static let cell = 6
    private static let cellDelta = 12
    private static let flatCellLimit = 0.45
    private static let rowDelta = 10
    private static let rowShare = 0.96
    private static let blankRunLimit = 0.4

    /// - Parameters:
    ///   - data: the screenshot's bytes.
    ///   - visibleShare: the share of its height the banner shows, from the top (`ProductBanner.visibleShare`).
    /// - Returns: nil when the bytes aren't an image.
    @concurrent
    static func isMostlyEmpty(_ data: Data, visibleShare: CGFloat) async -> Bool? {
        guard let (pixels, rows) = band(of: data, share: visibleShare) else { return nil }
        return flatCellShare(pixels, rows: rows) >= flatCellLimit || longestBlankRun(pixels, rows: rows) >= blankRunLimit
    }

    /// The top `share` of the image, drawn 96 px wide as RGBA (transparency on white). Returns the pixels and rows.
    private static func band(of data: Data, share: CGFloat) -> ([UInt8], Int)? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 256,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary),
              image.width > 0 else { return nil }
        let bandHeight = max(1, Int((CGFloat(image.height) * min(max(share, 0), 1)).rounded()))
        guard let cropped = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: bandHeight)) else {
            return nil
        }
        let width = sampleWidth
        let rows = max(1, Int((CGFloat(width) * CGFloat(bandHeight) / CGFloat(image.width)).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * rows * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: rows))
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: rows))
            return true
        }
        return drawn ? (pixels, rows) : nil
    }

    private static func flatCellShare(_ pixels: [UInt8], rows: Int) -> Double {
        let width = sampleWidth
        var flat = 0
        var total = 0
        var y = 0
        while y + cell <= rows {
            var x = 0
            while x + cell <= width {
                var low = (255, 255, 255)
                var high = (0, 0, 0)
                for row in y..<(y + cell) {
                    for column in x..<(x + cell) {
                        let i = (row * width + column) * 4
                        let (r, g, b) = (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
                        low = (min(low.0, r), min(low.1, g), min(low.2, b))
                        high = (max(high.0, r), max(high.1, g), max(high.2, b))
                    }
                }
                if high.0 - low.0 <= cellDelta, high.1 - low.1 <= cellDelta, high.2 - low.2 <= cellDelta { flat += 1 }
                total += 1
                x += cell
            }
            y += cell
        }
        return total == 0 ? 0 : Double(flat) / Double(total)
    }

    private static func longestBlankRun(_ pixels: [UInt8], rows: Int) -> Double {
        let width = sampleWidth
        var run = 0
        var longest = 0
        var bins = [Int](repeating: 0, count: 1 << 15)
        for row in 0..<rows {
            // The row's main color, in 5-bit steps.
            var touched: [Int] = []
            for column in 0..<width {
                let i = (row * width + column) * 4
                let key = Int(pixels[i] >> 3) << 10 | Int(pixels[i + 1] >> 3) << 5 | Int(pixels[i + 2] >> 3)
                if bins[key] == 0 { touched.append(key) }
                bins[key] += 1
            }
            let main = touched.max { bins[$0] < bins[$1] } ?? 0
            for key in touched { bins[key] = 0 }
            let color = ((main >> 10) << 3 + 4, ((main >> 5) & 31) << 3 + 4, (main & 31) << 3 + 4)
            var near = 0
            for column in 0..<width {
                let i = (row * width + column) * 4
                if abs(Int(pixels[i]) - color.0) <= rowDelta, abs(Int(pixels[i + 1]) - color.1) <= rowDelta,
                   abs(Int(pixels[i + 2]) - color.2) <= rowDelta { near += 1 }
            }
            if Double(near) / Double(width) >= rowShare {
                run += 1
                longest = max(longest, run)
            } else {
                run = 0
            }
        }
        return rows == 0 ? 0 : Double(longest) / Double(rows)
    }
}
