//
//  MacDeviceIcon.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.11.26.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The picture of another Mac, as Finder draws it: the system's device icon for the kind of Mac its name says
/// ("Jane’s MacBook Air" → a MacBook Air). A name that doesn't say its kind gets the generic Mac.
public enum MacDeviceIcon {
    // Most specific first ("MacBook Air" before "MacBook").
    private static let kinds: [(name: String, type: String)] = [
        ("MacBook Air", "com.apple.macbookair"),
        ("MacBook Pro", "com.apple.macbookpro"),
        ("MacBook", "com.apple.macbook"),
        ("iMac", "com.apple.imac"),
        ("Mac mini", "com.apple.macmini"),
        ("Mac Studio", "com.apple.macstudio"),
        ("Mac Pro", "com.apple.macpro"),
    ]

    // Drawn once per kind; lists ask for them on every update.
    @MainActor private static var cache: [String: NSImage] = [:]

    private static func typeIdentifier(forName name: String) -> String {
        kinds.first { name.localizedCaseInsensitiveContains($0.name) }?.type ?? "com.apple.mac"
    }

    @MainActor
    public static func image(forName name: String) -> NSImage {
        let identifier = typeIdentifier(forName: name)
        if let cached = cache[identifier] { return cached }
        let image: NSImage
        if let type = UTType(identifier) ?? UTType("com.apple.mac") {
            image = NSWorkspace.shared.icon(for: type)
        } else {
            image = NSImage(named: NSImage.computerName) ?? NSImage()
        }
        cache[identifier] = image
        return image
    }
}

/// `MacDeviceIcon` at a size.
public struct MacDeviceIconView: View {
    private let name: String
    private let size: CGFloat

    public init(name: String, size: CGFloat) {
        self.name = name
        self.size = size
    }

    public var body: some View {
        Image(nsImage: MacDeviceIcon.image(forName: name))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
