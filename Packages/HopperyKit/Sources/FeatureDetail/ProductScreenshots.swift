//
//  ProductScreenshots.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.09.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// The screenshot gallery (edge to edge, whole screenshots on the fill stage, click for the large viewer), with an
/// attribution line when the images come from the Mac App Store. One screenshot shows alone and larger, at 16:10
/// (a Mac window's shape), so its bottom isn't cut.
struct ProductScreenshots: View {
    let app: CatalogApp
    /// The screenshots shown here: all of them, the banner's too.
    let urls: [URL]
    /// Every screenshot, for the viewer.
    let viewerURLs: [URL]
    /// The screenshot the banner above shows, if any: the viewer starts it from the banner's large copy.
    var bannerURL: URL? = nil

    @Environment(\.screenshotViewer) private var viewer

    /// The gallery's thumbnail height; thumbnails are 1.6 times as wide.
    static let height: CGFloat = 292
    /// The gallery's thumbnail width.
    static let width: CGFloat = (height * 1.6).rounded()
    /// The size a gallery thumbnail is decoded at (twice its width), so the viewer's strip finds it in the cache.
    static let thumbnailPixels = Int(width * 2)
    /// The single screenshot at most: about two thumbnails wide, large enough to read without one image taking the
    /// whole first screen.
    static let singleMaxWidth: CGFloat = 620

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            if Set(urls).count == 1, let url = urls.first {
                Button {
                    open(url)
                } label: {
                    ArtworkView(url: url, aspect: 16.0 / 10, contentMode: .fit, maxPixelSize: ProductBanner.maxPixelSize)
                        .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.Radius.image, style: .continuous)
                                .strokeBorder(Color.brewHairline, lineWidth: 1)
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .pointerStyle(.zoomIn)
                .accessibilityLabel(localized("Screenshot of \(app.name)"))
                .accessibilityHint(localized("Opens a larger view"))
                .frame(maxWidth: Self.singleMaxWidth, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.pageMargin)
            } else {
                ScreenshotGallery(urls: urls, viewerURLs: viewerURLs, placeholders: bannerPlaceholder, height: Self.height)
            }
            if urls.contains(where: Self.isAppStoreImage) {
                // The Mac App Store page itself is linked once, in Details.
                Text("Screenshots from the Mac App Store", bundle: #bundle)
                    .secondaryText()
                    .padding(.horizontal, Theme.Spacing.pageMargin)
            }
        }
    }

    /// Opens the viewer on the single screenshot `url`, with every screenshot beside it, each starting from the copy
    /// the page already has.
    private func open(_ url: URL) {
        let all = viewerURLs.contains(url) ? viewerURLs : [url]
        viewer?.present(.init(
            urls: all,
            startIndex: all.firstIndex(of: url) ?? 0,
            placeholders: Self.viewerPlaceholders(for: all, large: [url, bannerURL].compactMap(\.self))
        ))
    }

    /// The banner's large copy, which the viewer shows for the banner's screenshot while it loads.
    private var bannerPlaceholder: [URL: RemoteImagePlaceholder] {
        guard let bannerURL else { return [:] }
        return [bannerURL: RemoteImagePlaceholder(url: bannerURL, maxPixelSize: ProductBanner.maxPixelSize)]
    }

    /// The copies the page has decoded for `urls`, for the viewer to show while each loads at full size: the
    /// gallery's thumbnails, and for `large` (the banner's, a single screenshot) the banner-sized copy. Without them
    /// every page of the viewer but the clicked one would show a spinner until its full-size decode lands.
    static func viewerPlaceholders(for urls: [URL], large: [URL]) -> [URL: RemoteImagePlaceholder] {
        var placeholders: [URL: RemoteImagePlaceholder] = [:]
        for url in urls {
            placeholders[url] = RemoteImagePlaceholder(url: ScreenshotURL.sized(url, width: thumbnailPixels),
                                                       maxPixelSize: CGFloat(thumbnailPixels))
        }
        for url in large {
            placeholders[url] = RemoteImagePlaceholder(url: url, maxPixelSize: ProductBanner.maxPixelSize)
        }
        return placeholders
    }

    /// Mac App Store artwork is served from Apple's `mzstatic.com` CDN.
    private static func isAppStoreImage(_ url: URL) -> Bool {
        url.host()?.lowercased().hasSuffix("mzstatic.com") == true
    }
}
