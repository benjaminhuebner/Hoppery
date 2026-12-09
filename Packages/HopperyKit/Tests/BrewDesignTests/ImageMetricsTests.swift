//
//  ImageMetricsTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.12.26.
//

@testable import BrewDesign
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite struct ImageMetricsTests {
    @Test("More headline checks at once than the Mac has cores all finish", .timeLimit(.minutes(1)))
    func manyHeadlineChecksAtOnceFinish() async throws {
        let plain = try #require(Self.screenshot(headline: nil))
        let headline = try #require(Self.screenshot(headline: "Organize windows"))
        let count = ProcessInfo.processInfo.activeProcessorCount * 3
        let answers = await withTaskGroup(of: (Int, Bool?).self) { group in
            for index in 0..<count {
                let data = index.isMultiple(of: 2) ? headline : plain
                group.addTask { (index, await ImageMetrics.hasHeadline(data)) }
            }
            return await group.reduce(into: [Bool?](repeating: nil, count: count)) { $0[$1.0] = $1.1 }
        }
        #expect(answers == (0..<count).map { $0.isMultiple(of: 2) })
    }

    /// A landscape PNG of one flat color, with `headline` set into it in large letters.
    private static func screenshot(headline: String?) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1200, height: 750, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(gray: 0.92, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 750))
        if let headline {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 90, nil)
            let text = NSAttributedString(string: headline, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1),
            ])
            context.textPosition = CGPoint(x: 60, y: 330)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
