//
//  HeroCarousel.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.07.26.
//

import BrewCore
import CoreImage
import SwiftUI

// MARK: - Hero item

/// One page of the hero carousel: an app and a landscape screenshot of it.
public struct HeroItem: Identifiable, Hashable, Sendable {
    public let app: CatalogApp
    public let screenshotURL: URL

    public var id: String { app.id.rawValue }

    public init(app: CatalogApp, screenshotURL: URL) {
        self.app = app
        self.screenshotURL = screenshotURL
    }
}

// MARK: - Carousel

/// A hero carousel of `HeroCard`s, as on a category page: one large card at a time that pages by swipe, by the page
/// dots below it, or by glass arrows that appear while the pointer is over it. It never advances on its own.
///
/// The frame comes from the aspect ratio, so it's correct on the first layout pass.
public struct HeroCarousel: View {
    private let items: [HeroItem]
    private let aspectRatio: CGFloat

    // Nil until the first scroll (the first page).
    @State private var currentID: HeroItem.ID?

    private static let arrowInset: CGFloat = 12

    /// - Parameter aspectRatio: width / height of the card.
    public init(items: [HeroItem], aspectRatio: CGFloat = 16.0 / 7) {
        self.items = items
        self.aspectRatio = aspectRatio
    }

    public var body: some View {
        let current = currentID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        VStack(spacing: 14) {
            Color.clear
                .aspectRatio(aspectRatio, contentMode: .fit)
                .overlay {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(items) { item in
                                HeroCard(app: item.app, screenshotURL: item.screenshotURL)
                                    .containerRelativeFrame([.horizontal, .vertical])
                                    .id(item.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .swipePaging(.paging)
                    .scrollPosition(id: $currentID)
                    // Not even with a mouse attached, where macOS would show them always.
                    .scrollIndicators(.never)
                }
                .clipShape(.rect(cornerRadius: Theme.Radius.hero, style: .continuous))
                .overlay {
                    HoverPagingArrows(
                        canGoBack: current > 0,
                        canGoForward: current < items.count - 1,
                        diameter: 40,
                        symbolSize: 15,
                        tint: .black.opacity(0.30),
                        go: { select(current + $0) }
                    )
                    .padding(.horizontal, Self.arrowInset)
                }
                .hoverScope()

            if items.count > 1 {
                PageDots(names: items.map(\.app.name), current: current, select: select)
            }
        }
    }

    private func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        withBrewAnimation(Theme.Motion.page) {
            currentID = items[index].id
        }
    }
}

/// Page dots: the current page a capsule, the others dots in the secondary color (they are buttons, so not the
/// tertiary color, which fails contrast). Each names its app in its tooltip and for VoiceOver.
private struct PageDots: View {
    let names: [String]
    let current: Int
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(names.indices, id: \.self) { index in
                Button {
                    select(index)
                } label: {
                    EmptyView()
                }
                .buttonStyle(PageDotStyle(isCurrent: index == current))
                .help(names[index])
                .accessibilityLabel("Show \(names[index])")
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
        }
        .brewAnimation(Theme.Motion.page, value: current)
    }
}

/// One page dot. The hover state lives in the style, so only the dot under the pointer redraws.
private struct PageDotStyle: ButtonStyle {
    let isCurrent: Bool

    func makeBody(configuration: Configuration) -> some View {
        Dot(isCurrent: isCurrent, isPressed: configuration.isPressed)
    }

    private struct Dot: View {
        let isCurrent: Bool
        let isPressed: Bool
        @State private var isHovered = false

        var body: some View {
            Capsule()
                .fill(isCurrent || isHovered ? Color.brewTextPrimary : Color.brewTextSecondary)
                .frame(width: isCurrent ? 20 : 6, height: 6)
                .opacity(isPressed ? 0.6 : 1)
                .frame(width: isCurrent ? 28 : 16, height: 16)
                .contentShape(.rect)
                .onHover { hovering in
                    withAnimation(Theme.Motion.hover) { isHovered = hovering }
                }
        }
    }
}

// MARK: - Card

/// A hero page: a screenshot fills the card, and under the text the same screenshot turns into a frosted band
/// (`FrostedBand`) holding the app's name, what it does and the Get pill. The same in light and dark mode. The card
/// opens the product page.
public struct HeroCard: View {
    /// The size the card decodes its screenshot at (longest side, in pixels).
    public static let screenshotPixelSize: CGFloat = 2400

    private let app: CatalogApp
    private let screenshotURL: URL

    // Measured from the text.
    @State private var bandHeight: CGFloat = 0

    init(app: CatalogApp, screenshotURL: URL) {
        self.app = app
        self.screenshotURL = screenshotURL
    }

    public var body: some View {
        ArtworkView(url: screenshotURL, maxPixelSize: Self.screenshotPixelSize)
            .overlay { FrostedBand(url: screenshotURL, height: bandHeight) }
            .allowsHitTesting(false)
            .overlay(alignment: .bottom) {
                HStack(alignment: .center, spacing: Theme.Spacing.xl) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(app.name).heroTitle()
                        if let subtitle = app.displaySubtitle {
                            Text(subtitle)
                                .font(Theme.Typography.body)
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                    }
                    .allowsHitTesting(false)
                    Spacer(minLength: Theme.Spacing.xl)
                    GetButton(app: app, size: .large)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bandHeight = $0 }
                .environment(\.colorScheme, .dark)
            }
            .background { ProductLinkLayer(app: app) }
            .appContextMenu(app)
    }
}

/// A screenshot as a soft, blurred backdrop: decoded at 320 px, blurred once with Core Image off the main actor,
/// cached, and drawn as a plain bitmap. Aspect-fill like `ArtworkView`, so it lies over the sharp copy. The same
/// pass measures the mean relative luminance of the bottom 35 % and reports it through `luminance`.
struct BlurredImage: View {
    let url: URL
    @Binding var luminance: Double?
    /// The blur's radius on the 320 px picture.
    var radius: Double = 10

    @EnvironmentModel private var model
    @State private var image: NSImage?

    private static let cache = NSCache<NSString, NSImage>()
    private static let luminanceCache = NSCache<NSString, NSNumber>()

    private var key: NSString { "\(url.absoluteString)#\(radius)" as NSString }

    var body: some View {
        Group {
            if let image = image ?? Self.cache.object(forKey: key) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: key as String) {
            if let cached = Self.cache.object(forKey: key) {
                image = cached
                luminance = Self.luminanceCache.object(forKey: key)?.doubleValue
                return
            }
            let artwork = model.services.artwork
            await ImageCache.shared.preload(url, maxPixelSize: 320, artwork: artwork)
            guard let small = ImageCache.shared.cachedImage(url, maxPixelSize: 320),
                  let cgImage = small.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let size = small.size
            let measured = await Task.detached(priority: .utility) { () -> (CGImage, Double?)? in
                guard let blurred = Self.blur(cgImage, radius: radius) else { return nil }
                return (blurred, Self.bottomLuminance(blurred))
            }.value
            guard let (blurred, mean) = measured, !Task.isCancelled else { return }
            let result = NSImage(cgImage: blurred, size: size)
            Self.cache.setObject(result, forKey: key)
            if let mean { Self.luminanceCache.setObject(NSNumber(value: mean), forKey: key) }
            withBrewAnimation(Theme.Motion.fade) {
                image = result
                luminance = mean
            }
        }
    }

    /// The mean relative luminance (0…1) of the bottom 35 % of `image`, where the band lies.
    private nonisolated static func bottomLuminance(_ image: CGImage) -> Double? {
        let input = CIImage(cgImage: image)
        let extent = input.extent
        // Core Image's origin is the bottom left.
        let bottom = CGRect(x: extent.minX, y: extent.minY, width: extent.width, height: extent.height * 0.35)
        guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(CIVector(cgRect: bottom), forKey: kCIInputExtentKey)
        guard let output = filter.outputImage, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.useSoftwareRenderer: false]).render(
            output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8, colorSpace: sRGB
        )
        func linear(_ value: UInt8) -> Double {
            let c = Double(value) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(pixel[0]) + 0.7152 * linear(pixel[1]) + 0.0722 * linear(pixel[2])
    }

    private nonisolated static func blur(_ image: CGImage, radius: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(output, from: input.extent)
    }
}
