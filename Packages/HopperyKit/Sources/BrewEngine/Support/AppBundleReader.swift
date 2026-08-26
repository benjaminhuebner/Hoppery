//
//  AppBundleReader.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 26.08.26.
//

import BrewCore
import Foundation

/// Version and identity of an installed .app bundle, read straight from its Info.plist.
struct AppBundleInfo: Sendable, Hashable {
    let url: URL
    /// `CFBundleShortVersionString`, falling back to `CFBundleVersion`.
    let version: String?
    let bundleIdentifier: String?
}

enum AppBundleReader {
    static func read(at url: URL) -> AppBundleInfo? {
        let plistURL = url.appending(path: "Contents/Info.plist", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }

        func string(_ key: String) -> String? { (plist[key] as? String)?.nonBlank }
        return AppBundleInfo(
            url: url,
            version: string("CFBundleShortVersionString") ?? string("CFBundleVersion"),
            bundleIdentifier: string("CFBundleIdentifier")
        )
    }
}
