//
//  LocalApps.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.08.26.
//

import AppKit
import Foundation

/// App bundles on this Mac, looked up in the file system and LaunchServices. Nothing here touches the main actor.
enum LocalApps {
    private static let systemApplications = URL(fileURLWithPath: "/Applications")
    private static var userApplications: URL { ShellEnvironment.homeDirectory.appending(path: "Applications") }

    /// `[lowercased bundle file name: url]` for /Applications, /Applications/Utilities and ~/Applications.
    static func scan() -> [String: URL] {
        #if DEBUG
        if let sample = SampleAppBundles.bundles { return sample }
        #endif
        let fm = FileManager.default
        let dirs = [
            systemApplications,
            URL(fileURLWithPath: "/Applications/Utilities"),
            userApplications,
        ]
        var result: [String: URL] = [:]
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in items where url.pathExtension == "app" {
                result[url.lastPathComponent.lowercased()] = url
            }
        }
        return result
    }

    /// Where an app's bundle is when its package doesn't name a path that exists: the first of `artifacts`
    /// (cask `app` artifacts, e.g. "Firefox.app") found in /Applications or ~/Applications, otherwise the app
    /// LaunchServices knows for `bundleID`.
    static func bundleURL(artifacts: [String], bundleID: String?) -> URL? {
        #if DEBUG
        if let sample = SampleAppBundles.bundles {
            return artifacts.lazy.compactMap { sample[URL(fileURLWithPath: $0).lastPathComponent.lowercased()] }.first
        }
        #endif
        for artifact in artifacts {
            let name = URL(fileURLWithPath: artifact).lastPathComponent
            for directory in [systemApplications, userApplications] {
                let url = directory.appending(path: name)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }
}

#if DEBUG
/// Debug builds: the app bundles reported in place of this Mac's, keyed like `LocalApps.scan()`. Set once at launch,
/// before the model first looks, and never changed after.
public enum SampleAppBundles {
    nonisolated(unsafe) public static var bundles: [String: URL]?
}
#endif
