//
//  ScreenshotGallery.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.09.26.
//

import BrewCore
import SwiftUI

/// The product page's screenshot row; a click opens the large viewer over the window. Place it without horizontal
/// padding: it bleeds to the window edges and insets the row by the page margin. Every thumbnail reserves its frame
/// and loads once the row is on screen, so scrolling and the viewer find them ready.
public struct ScreenshotGallery: View {
    private let urls: [URL]
    private let viewerURLs: [URL]
    private let placeholders: [URL: RemoteImagePlaceholder]
    private let height: CGFloat
    private let contentMargin = Theme.Spacing.pageMargin

    @EnvironmentModel private var model
    @Environment(\.screenshotViewer) private var viewerHost
    @State private var scrolledID: URL?
    @State private var viewer: ScreenshotViewerState.Request?

    /// - Parameters:
    ///   - viewerURLs: what the viewer pages through when the row leaves some out; nil means the row's.
    ///   - placeholders: copies already loaded on the page, shown by the viewer at once over the row's thumbnails.
    ///   - height: thumbnail height; the width is 16:10 of it.
    public init(
        urls: [URL], viewerURLs: [URL]? = nil, placeholders: [URL: RemoteImagePlaceholder] = [:], height: CGFloat = 292
    ) {
        var seen = Set<URL>()
        self.urls = urls.filter { seen.insert($0).inserted }
        var seenAll = Set<URL>()
        self.viewerURLs = (viewerURLs ?? urls).filter { seenAll.insert($0).inserted }
        self.placeholders = placeholders
        self.height = height
    }

    private var width: CGFloat { (height * 1.6).rounded() }

    // Twice the width, for Retina.
    private var thumbnailPixels: CGFloat { width * 2 }

    public var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Theme.Spacing.itemGap) {
                ForEach(Array(urls.enumerated()), id: \.element) { position, url in
                    Button { open(url) } label: {
                        ArtworkView(url: thumbnailURL(url), contentMode: .fit, maxPixelSize: thumbnailPixels)
                            .frame(width: width, height: height)
                            .clipShape(.rect(cornerRadius: Theme.Radius.image, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Theme.Radius.image, style: .continuous)
                                    .strokeBorder(Color.brewHairline, lineWidth: 1)
                            }
                            .hoverScope()
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.zoomIn)
                    .accessibilityLabel(localized("Screenshot \(position + 1) of \(urls.count)"))
                    .accessibilityHint(localized("Opens a larger view"))
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.never)
        .swipePaging(.viewAligned(step: width + Theme.Spacing.itemGap))
        .scrollPosition(id: $scrolledID, anchor: .leading)
        .contentMargins(.horizontal, contentMargin, for: .scrollContent)
        .frame(height: height)
        .hoverPaging(
            canGoBack: currentIndex > 0, canGoForward: currentIndex < urls.count - 1,
            inset: Theme.Spacing.pageMargin + 12, go: go
        )
        // Without a window to show it over (a preview), the viewer is a sheet.
        .sheet(item: $viewer) { request in
            ScreenshotViewer(request: request) { viewer = nil }
                .frame(minWidth: 860, idealWidth: 1180, minHeight: 600, idealHeight: 820)
        }
        .task(id: urls) { await preloadThumbnails() }
    }

    private var currentIndex: Int {
        scrolledID.flatMap { urls.firstIndex(of: $0) } ?? 0
    }

    /// A Mac App Store screenshot comes at the thumbnail's size instead of 2880 px.
    private func thumbnailURL(_ url: URL) -> URL {
        ScreenshotURL.sized(url, width: Int(thumbnailPixels.rounded(.up)))
    }

    private func open(_ url: URL) {
        let all = viewerURLs.contains(url) ? viewerURLs : urls
        // The row's thumbnails are what's on screen; a given copy is larger (the banner's) and wins.
        let row = Dictionary(uniqueKeysWithValues: urls.map { url in
            (url, RemoteImagePlaceholder(url: thumbnailURL(url), maxPixelSize: thumbnailPixels))
        })
        let request = ScreenshotViewerState.Request(
            urls: all,
            startIndex: all.firstIndex(of: url) ?? 0,
            placeholders: row.merging(placeholders) { _, given in given }
        )
        if let viewerHost {
            viewerHost.present(request)
        } else {
            viewer = request
        }
    }

    private func go(_ delta: Int) {
        let target = min(max(currentIndex + delta, 0), urls.count - 1)
        guard urls.indices.contains(target) else { return }
        withBrewAnimation(Theme.Motion.page) { scrolledID = urls[target] }
    }

    /// Loads every thumbnail in row order, sharing the loads of those already on screen.
    private func preloadThumbnails() async {
        let artwork = model.services.artwork
        let pixels = thumbnailPixels
        for url in urls.map(thumbnailURL) {
            guard !Task.isCancelled else { return }
            await ImageCache.shared.preload(url, maxPixelSize: pixels, artwork: artwork)
        }
    }
}

#Preview("Screenshot gallery") {
    let urls = (1...4).map { URL(string: "https://example.com/shot\($0).png")! }
    return BrewPreviewPair(padding: 0) {
        ScreenshotGallery(urls: urls, height: 180)
            .padding(.vertical, Theme.Spacing.xl)
    }
    .frame(width: 1100, height: 260)
    .environment(HopperyModel.preview())
}
