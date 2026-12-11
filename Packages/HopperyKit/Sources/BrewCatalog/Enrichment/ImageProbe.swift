//
//  ImageProbe.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 11.12.26.
//

import BrewCore
import Foundation

/// The start of an image file on the web: its type and pixel size without downloading all of it.
struct ImageProbe: Sendable {
    /// Enough of the file for ImageIO to read type and pixel size (PNG IHDR, JPEG SOF after EXIF/ICC, WebP, GIF,
    /// HEIC ispe).
    static let byteCount = 256 * 1024

    var info: ScreenshotHeuristics.ImageInfo
    /// The probe's hash plus the announced length: pictures made from one template (same window chrome or header
    /// band) can share their first tens of kilobytes without being the same picture.
    var digest: String
    /// The whole file's size as the server announces it, -1 when it doesn't.
    var expectedLength: Int64

    /// `.some(nil)` when the address isn't an image, nil when it couldn't be fetched for a transient reason.
    static func fetch(_ url: URL, userAgent: String = UserAgent.hoppery, session: URLSession) async -> ImageProbe?? {
        let request = CatalogHTTPClient.request(url, timeout: 20, userAgent: userAgent, accept: "image/*")
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await CatalogHTTPClient.fetchLimited(
                request, maxBytes: byteCount, deadline: 20, truncate: true, session: session,
                delegate: RedirectPolicy(maxHops: 10, allowsHTTP: true))
        } catch {
            return CatalogFetchError.isTransient(error) ? nil : .some(nil)
        }
        guard let info = ScreenshotHeuristics.imageInfo(of: data) else { return .some(nil) }
        let length = response.expectedContentLength
        return ImageProbe(info: info, digest: "\(data.sha256Hex):\(length)", expectedLength: length)
    }
}
