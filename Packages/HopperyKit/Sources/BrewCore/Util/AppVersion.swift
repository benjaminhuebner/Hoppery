//
//  AppVersion.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

import Foundation

/// The running copy's version and the Mac it runs on, for support texts, links and the user agent.
public enum AppVersion {
    /// "1.0", from the main bundle (Hoppery.app also for the programs inside it).
    public static var version: String { string("CFBundleShortVersionString") ?? "1.0" }
    public static var build: String { string("CFBundleVersion") ?? "?" }
    /// "1.0 (42)".
    public static var display: String { "\(version) (\(build))" }

    /// "macOS 26.1.0, Apple silicon".
    public static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let chip = ShellEnvironment.isAppleSilicon ? "Apple silicon" : "Intel"
        return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion), \(chip)"
    }

    private static func string(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }
}
