//
//  TestSupport.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.07.26.
//

import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Thread-safe request log for assertions.
final class RequestLog: Sendable {
    private let entries = Mutex<[URLRequest]>([])
    func record(_ request: URLRequest) { entries.withLock { $0.append(request) } }
    var all: [URLRequest] { entries.withLock { $0 } }
    func count(path: String) -> Int { all.filter { $0.url?.path() == path }.count }
}

enum TestImages {
    /// A PNG of the given pixel size.
    static func png(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.6, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// A PNG of random pixels: it barely compresses, so the file is large (≈ 4 bytes per pixel).
    static func noisyPNG(width: Int, height: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        let pixels = (0..<(width * height * 4)).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }

    /// A solid image in another format (JPEG, GIF, TIFF).
    static func encoded(_ type: UTType, width: Int, height: Int) -> Data {
        let png = png(width: width, height: height)
        let source = CGImageSourceCreateWithData(png as CFData, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
}

/// Holds stub answers on the URL loading thread until `open()`. A stub never waits longer than `limit`, so a test
/// that fails before opening the gate doesn't hang.
final class StubGate: Sendable {
    private let semaphore = DispatchSemaphore(value: 0)

    func open() { semaphore.signal() }

    func wait(limit: TimeInterval = 10) {
        // Passes the signal on, so every waiter gets through once the gate is open.
        if semaphore.wait(timeout: .now() + limit) == .success { semaphore.signal() }
    }
}

/// Checks `condition` until it holds, at most for `limit`; whether it held.
func eventually(within limit: Duration = .seconds(5), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + limit
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// A new folder inside this test process's own, which is removed when the process exits.
func temporaryDirectory() -> URL {
    temporaryRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
}

private let temporaryRoot: URL = {
    atexit { try? FileManager.default.removeItem(at: temporaryRootPath()) }
    return temporaryRootPath()
}()

private func temporaryRootPath() -> URL {
    FileManager.default.temporaryDirectory.appending(
        path: "BrewCatalogTests-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
}
