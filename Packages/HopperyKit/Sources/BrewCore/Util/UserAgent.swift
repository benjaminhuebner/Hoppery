//
//  UserAgent.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 19.07.26.
//

public enum UserAgent {
    /// Sent to every API and download Hoppery talks to.
    public static let hoppery = "Hoppery/\(AppVersion.version) (macOS)"
    /// Some homepages only serve their full `<head>` to browsers.
    public static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
}
