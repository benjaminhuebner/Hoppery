//
//  LiveArtworkService.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.08.26.
//

import AppKit
import BrewCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The production `ArtworkService`.
///
/// Icons: the installed app's own icon → the catalog's icon URL → CaskFlow's icon from both hosts when that
/// failed → Mac App Store artwork by bundle id → the icon the app's own pages show (`IconFinder`). Concurrent
/// requests for the same image share one download.
public actor LiveArtworkService: ArtworkService {
    private let store: ImageStore
    private let session: URLSession
    private let appStore: AppStoreLookup
    private var inFlight: [String: Task<Data?, Never>] = [:]
    /// What `IconFinder` found for each app (`found-icons.json` in the cache folder), read on first use.
    private var foundIcons: [String: FoundIcon]?
    private let foundIconsURL: URL

    /// The icon found on an app's own pages, or that they show none.
    private struct FoundIcon: Codable {
        var url: URL?
        /// The pages that were looked at; other pages are looked at anew.
        var pages: [URL]
        var checkedAt: Date

        /// A found icon is looked for again after a month, a missing one after a day.
        func answers(_ pages: [URL]) -> Bool {
            pages == self.pages && checkedAt.addingTimeInterval((url != nil ? 30 : 1) * 24 * 3600) > .now
        }
    }

    /// Icons are rendered at this pixel size.
    private static let iconPixels = 256
    private static let maxImageBytes = 25 * 1024 * 1024

    public init(cacheDirectory: URL = ShellEnvironment.cachesDirectory.appending(path: "Artwork"),
                session: URLSession = .brewCatalog, maxDiskBytes: Int = 200 * 1024 * 1024) {
        store = ImageStore(directory: cacheDirectory, maxDiskBytes: maxDiskBytes)
        self.session = session
        foundIconsURL = cacheDirectory.appending(path: "found-icons.json", directoryHint: .notDirectory)
        appStore = AppStoreLookup(directory: cacheDirectory.appending(path: "AppStore", directoryHint: .isDirectory),
                                  session: session)
    }

    public func imageData(at url: URL) async -> Data? {
        let key = url.absoluteString
        if let cached = store.memory(key) { return cached }
        if store.isFailing(key) { return nil }
        let store = self.store
        let session = self.session
        return await coalesced("image|" + key) { _ in await Self.loadImage(url, key: key, store: store, session: session) }
    }

    public func clearCache() async {
        store.removeAll()
        foundIcons = [:]
        await appStore.clear()
    }

    private func knownIcons() -> [String: FoundIcon] {
        if let foundIcons { return foundIcons }
        let read = (try? Data(contentsOf: foundIconsURL))
            .flatMap { try? JSONDecoder.brew.decode([String: FoundIcon].self, from: $0) } ?? [:]
        foundIcons = read
        return read
    }

    /// The same CaskFlow icon straight from GitHub: jsDelivr answers 403 for uncached icons while the icons branch is
    /// over its 50 MB package limit.
    private static func caskFlowIconMirrorURL(token: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/alielsokary/CaskFlow/icons/\(token).png")!
    }

    /// The bundle's icon as a 256×256 PNG.
    @concurrent
    static func renderInstalledIcon(at appPath: URL) async -> Data? {
        guard FileManager.default.fileExists(atPath: appPath.path) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: appPath.path)
        // The returned image reports 32×32; setting the size first makes AppKit pick the large representation.
        image.size = NSSize(width: iconPixels, height: iconPixels)
        var rect = CGRect(x: 0, y: 0, width: iconPixels, height: iconPixels)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return pngData(cgImage)
    }
}
