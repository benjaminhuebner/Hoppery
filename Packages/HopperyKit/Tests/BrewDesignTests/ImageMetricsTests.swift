//
//  ImageMetricsTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.12.26.
//

@testable import BrewDesign
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite struct ImageMetricsTests {
    @Test("More headline checks at once than the Mac has cores all finish", .timeLimit(.minutes(1)))
    func manyHeadlineChecksAtOnceFinish() async throws {
        let data = try #require(Self.screenshotWithoutText())
        let count = ProcessInfo.processInfo.activeProcessorCount * 3
        let answers = await withTaskGroup(of: Bool?.self) { group in
            for _ in 0..<count {
                group.addTask { await ImageMetrics.hasHeadline(data) }
            }
            return await group.reduce(into: [Bool?]()) { $0.append($1) }
        }
        #expect(answers == Array(repeating: false, count: count))
    }

    /// A landscape PNG of one flat color.
    private static func screenshotWithoutText() -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1200, height: 750, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(gray: 0.92, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 750))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
