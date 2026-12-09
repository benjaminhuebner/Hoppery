//
//  ProductLinks.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

import AppKit
import Foundation

/// Where the Help menu and the About window lead.
enum ProductLinks {
    static let website = url("https://hoppery.benjaminhuebner.com")
    static let support = url("https://hoppery.benjaminhuebner.com/support")
    static let guide = url("https://github.com/benjaminhuebner/Hoppery#readme")
    static let sourceCode = url("https://github.com/benjaminhuebner/Hoppery")
    static let developer = url("https://benjaminhuebner.com")
    static let email = "hello@benjaminhuebner.com"

    /// A new GitHub issue from the bug report form, with the version and the Mac filled in.
    static func bugReport(version: String, system: String) -> URL {
        var components = URLComponents(string: "https://github.com/benjaminhuebner/Hoppery/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "template", value: "bug_report.yml"),
            URLQueryItem(name: "version", value: version),
            URLQueryItem(name: "macos", value: system),
        ]
        return components?.url ?? sourceCode
    }

    /// An email to support with the version and the Mac in the subject.
    static func email(version: String) -> URL {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = email
        components.queryItems = [URLQueryItem(name: "subject", value: "Hoppery \(version)")]
        return components.url ?? support
    }

    private static func url(_ string: StaticString) -> URL {
        guard let url = URL(string: "\(string)") else { preconditionFailure("Malformed link: \(string)") }
        return url
    }
}
