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

/// The production `ArtworkService`. Icon sources in order: the installed app, the catalog URL, CaskFlow (both hosts),
/// the Mac App Store by bundle id, the app's own pages (`IconFinder`). Concurrent requests share one download.
public actor LiveArtworkService: ArtworkService {
    private let store: ImageStore
    private let session: URLSession
    private let appStore: AppStoreLookup
    private var inFlight: [String: Task<Data?, Never>] = [:]
    /// Callers waiting on an `inFlight` task that another caller started.
    private var joined: [String: Int] = [:]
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

    // MARK: ArtworkService

    public func iconData(for request: ArtworkRequest) async -> Data? {
        let key = "icon|\(request.appID.rawValue)|\(request.appPath?.path ?? "")|\(request.iconURL?.absoluteString ?? "")"
            + (request.iconPages.isEmpty ? "" : "|" + request.iconPages.map(\.absoluteString).joined(separator: " "))
        if let cached = store.memory(key) { return cached }
        if store.isFailing(key) { return nil }
        let data = await coalesced(key) { service in await service.resolveIcon(request) }
        if let data {
            store.setMemory(data, for: key)
        } else {
            // Only dedupes near-simultaneous misses: each step keeps its own failure cache, so a longer time here
            // would only delay recovery after a network outage.
            store.markFailed(key, for: 60)
        }
        return data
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

    // MARK: Internals

    /// How many callers now wait on the download of `url` that another caller started.
    func joinedCallers(imageAt url: URL) -> Int {
        joined["image|" + url.absoluteString] ?? 0
    }

    private func coalesced(_ key: String, _ work: @escaping @Sendable (LiveArtworkService) async -> Data?) async -> Data? {
        if let running = inFlight[key] {
            joined[key, default: 0] += 1
            defer { joined[key] = joined[key].flatMap { $0 > 1 ? $0 - 1 : nil } }
            return await running.value
        }
        let task = Task { await work(self) }
        inFlight[key] = task
        let data = await task.value
        inFlight[key] = nil
        return data
    }

    private func resolveIcon(_ request: ArtworkRequest) async -> Data? {
        if let appPath = request.appPath, let data = await Self.renderInstalledIcon(at: appPath) {
            return data
        }
        if let url = request.iconURL, let data = await imageData(at: url) {
            return data
        }
        // The icon URL failed: try CaskFlow's icon from both hosts. A cask without an icon URL has no CaskFlow icon.
        if request.appID.kind == .cask, request.hasCaskFlowIcon, let explicit = request.iconURL {
            let token = request.appID.token
            for fallback in [HopperyAPI.caskFlowIconURL(token: token), Self.caskFlowIconMirrorURL(token: token)]
            where fallback != explicit {
                if let data = await imageData(at: fallback) { return data }
            }
        }
        if let bundleID = request.bundleIdentifier?.nonBlank,
           let artwork = await appStore.lookup(bundleID: bundleID).listing?.artworkURL,
           let data = await imageData(at: artwork) {
            return data
        }
        return await iconFromOwnPages(request)
    }

    /// The first square candidate the app's own pages show. The answer, also "none", is kept (`FoundIcon`) so the
    /// pages aren't fetched at every launch; a page or picture that couldn't be loaded is tried again next time.
    private func iconFromOwnPages(_ request: ArtworkRequest) async -> Data? {
        guard !request.iconPages.isEmpty else { return nil }
        let id = request.appID.rawValue
        if let known = knownIcons()[id], known.answers(request.iconPages) {
            guard let url = known.url else { return nil }
            if let data = await imageData(at: url) { return data }
        }
        // Page by page: the homepage isn't fetched when the repository's README has the icon.
        let finder = IconFinder(session: session)
        var sawAll = true
        for page in request.iconPages {
            guard case .candidates(let candidates) = await finder.candidates(on: page) else {
                sawAll = false
                continue
            }
            for url in candidates.prefix(4) {
                guard let data = await imageData(at: url) else {
                    sawAll = false
                    continue
                }
                guard IconFinder.isIcon(data) else { continue }
                keep(FoundIcon(url: url, pages: request.iconPages, checkedAt: .now), for: id)
                return data
            }
        }
        if sawAll { keep(FoundIcon(url: nil, pages: request.iconPages, checkedAt: .now), for: id) }
        return nil
    }

    private func knownIcons() -> [String: FoundIcon] {
        if let foundIcons { return foundIcons }
        let read = (try? Data(contentsOf: foundIconsURL))
            .flatMap { try? JSONDecoder.brew.decode([String: FoundIcon].self, from: $0) } ?? [:]
        foundIcons = read
        return read
    }

    private func keep(_ icon: FoundIcon, for id: String) {
        var icons = knownIcons()
        icons[id] = icon
        foundIcons = icons
        guard let data = try? JSONEncoder.brew.encode(icons) else { return }
        try? FileManager.default.createDirectory(at: foundIconsURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: foundIconsURL, options: .atomic)
    }

    /// The same CaskFlow icon straight from GitHub: jsDelivr answers 403 for uncached icons while the icons branch is
    /// over its 50 MB package limit.
    private static func caskFlowIconMirrorURL(token: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/alielsokary/CaskFlow/icons/\(token).png")!
    }

    @concurrent
    private static func loadImage(_ url: URL, key: String, store: ImageStore, session: URLSession) async -> Data? {
        if let data = store.disk(key) {
            store.setMemory(data, for: key)
            return data
        }
        // Web images only: URLs come from the catalog and other untrusted data, so local files are never read.
        let scheme = url.scheme?.lowercased()
        guard scheme == "https" || scheme == "http" else { return nil }
        let request = CatalogHTTPClient.request(url, timeout: 30, accept: "image/*")
        do {
            // Streamed with a cap: a correct Content-Length over the limit is rejected before the body arrives.
            let (data, _) = try await CatalogHTTPClient.fetchLimited(request, maxBytes: maxImageBytes, deadline: 120,
                                                                     session: session)
            guard ImageStore.isImage(data) else {
                store.markFailed(key, for: 6 * 3600)
                return nil
            }
            store.setDisk(data, for: key)
            store.setMemory(data, for: key)
            return data
        } catch CatalogFetchError.http(let status, _) {
            // Gone is gone for a while; 401/403/429 (CDN limits) and 5xx often recover within minutes.
            store.markFailed(key, for: [404, 410].contains(status) ? 6 * 3600 : 5 * 60)
            return nil
        } catch CatalogFetchError.tooLarge, CatalogFetchError.notHTTP {
            store.markFailed(key, for: 6 * 3600)
            return nil
        } catch {
            if !error.isCancellation { store.markFailed(key, for: 60) }
            return nil
        }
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

    private static func pngData(_ image: CGImage) -> Data? {
        let pixels = iconPixels
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let scaled = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, scaled, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
