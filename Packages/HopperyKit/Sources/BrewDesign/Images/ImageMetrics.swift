//
//  ImageMetrics.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.07.26.
//

import BrewCore
import Foundation
import ImageIO
import Vision

/// Image facts read from the file header (size) or from a small copy (a headline set into it), without decoding the
/// full pixels. Used to choose which screenshot a tile, hero or banner shows: a screenshot with a headline set into it
/// (store art) is never one; the gallery and the viewer still list it.
nonisolated public enum ImageMetrics {
    /// Pixel size of the first image in `data`, with EXIF rotation applied.
    @concurrent
    public static func pixelSize(of data: Data) async -> CGSize? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        // Orientations 5–8 are rotated by 90°.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    // Vision waits for work of its own on Swift's thread pool, so passes run on every pool thread at once never finish
    // (four lookups on a Mac with four cores). The passes run one after another, outside the pool.
    private static let visionQueue = DispatchQueue(label: "ImageMetrics.headline")

    /// Whether the image has a headline set into it: text with letters taller than 4.5 % of the image (an app's own
    /// interface text is far smaller). Nil when it couldn't tell, never "clean" by default.
    static func hasHeadline(_ data: Data) async -> Bool? {
        await withCheckedContinuation { continuation in
            visionQueue.async { continuation.resume(returning: recognizeHeadline(in: data)) }
        }
    }

    private static func recognizeHeadline(in data: Data) -> Bool? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 800,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return nil
        }
        return (request.results ?? []).contains { observation in
            observation.boundingBox.height > 0.045
                && (observation.topCandidates(1).first?.string.count ?? 0) >= 6
        }
    }

    /// Whether the screenshot at `url`, whose bytes the caller already holds, has a headline set into it. Answers are
    /// kept across launches, so the Vision pass runs once per screenshot; nil (couldn't tell) isn't kept.
    public static func hasHeadline(_ data: Data, url: URL) async -> Bool? {
        if let known = await HeadlineMemo.shared.answer(for: url) { return known }
        guard let answer = await hasHeadline(data) else { return nil }
        await HeadlineMemo.shared.remember(answer, for: url)
        return answer
    }

    /// Whether the screenshot at `url` has a headline set into it, downloading it through the artwork service (which
    /// caches the bytes for the view that shows it). Nil when it can't be read right now: don't treat it as clean.
    public static func hasHeadline(at url: URL, artwork: any ArtworkService) async -> Bool? {
        if let known = await HeadlineMemo.shared.answer(for: url) { return known }
        guard let data = await artwork.imageData(at: url) else { return nil }
        return await hasHeadline(data, url: url)
    }

    /// A screenshot that can fill a wide card: landscape (at least 1.3 : 1, not a banner) and at least 900 px wide.
    public static func isLandscapeScreenshot(_ size: CGSize) -> Bool {
        let ratio = size.width / size.height
        return ratio >= 1.3 && ratio <= 3 && size.width >= 900
    }
}

extension ImageMetrics {
    /// Forgets every kept headline answer, in memory and on disk (Clear Cache).
    @MainActor
    public static func forgetHeadlines() {
        HeadlineMemo.shared.removeAll()
    }
}

/// The answers of `ImageMetrics.hasHeadline(_:url:)` per URL, in memory and in a file in the caches folder, so a
/// launch doesn't run Vision over Discover's screenshots again while the page is first scrolled.
@MainActor
private final class HeadlineMemo {
    static let shared = HeadlineMemo()

    private var answers: [String: Bool]
    private var saveTask: Task<Void, Never>?

    private static var file: URL { ShellEnvironment.cachesDirectory.appending(path: "Headlines.json") }
    // Past this many answers the file starts over.
    private static let limit = 6000

    private init() {
        answers = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder.brew.decode([String: Bool].self, from: $0) } ?? [:]
    }

    func answer(for url: URL) -> Bool? { answers[url.absoluteString] }

    func remember(_ answer: Bool, for url: URL) {
        if answers.count >= Self.limit { answers.removeAll() }
        answers[url.absoluteString] = answer
        scheduleSave()
    }

    func removeAll() {
        answers.removeAll()
        saveTask?.cancel()
        try? FileManager.default.removeItem(at: Self.file)
    }

    /// One write for a burst of answers, two seconds after the last one, off the main actor.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let data = try? JSONEncoder.brew.encode(answers) else { return }
            let file = Self.file
            await Task.detached(priority: .utility) { try? data.write(to: file, options: .atomic) }.value
        }
    }
}
