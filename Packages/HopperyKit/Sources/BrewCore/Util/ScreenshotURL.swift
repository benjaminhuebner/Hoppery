//
//  ScreenshotURL.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.08.26.
//

import Foundation

/// Screenshot addresses at the size a view needs.
public enum ScreenshotURL {
    /// The same Mac App Store screenshot rendered at most `width` pixels wide: Apple's image CDN (`mzstatic.com`)
    /// renders any size asked for in the file name (`…/2880x1800bb.jpg` → `…/1280x800bb.jpg`), so a thumbnail row
    /// downloads a fraction of the bytes. Other addresses are returned as they are.
    public static func sized(_ url: URL, width: Int) -> URL {
        guard url.host()?.lowercased().hasSuffix("mzstatic.com") == true else { return url }
        let last = url.lastPathComponent
        guard let match = last.firstMatch(of: #/^(\d+)x(\d+)([a-z]*)\.(png|jpg|jpeg|webp)$/#),
              let currentWidth = Int(match.output.1), let currentHeight = Int(match.output.2),
              currentWidth > width, currentWidth > 0 else { return url }
        let height = Int((Double(currentHeight) * Double(width) / Double(currentWidth)).rounded())
        return url.deletingLastPathComponent().appending(path: "\(width)x\(height)bb.jpg")
    }
}
