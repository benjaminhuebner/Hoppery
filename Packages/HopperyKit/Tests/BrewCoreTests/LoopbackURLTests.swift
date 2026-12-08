//
//  LoopbackURLTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 29.11.26.
//

import Foundation
import Testing
@testable import BrewCore

@Suite struct LoopbackURLTests {
    @Test(arguments: [
        ("https://example.com/catalog.json", true),
        ("https://localhost:8787/api/v1", true),
        ("http://127.0.0.1:8787/api/v1", false),
        ("http://localhost:8787/api/v1", false),
        ("http://[::1]:8787/", false),
        ("http://example.com/catalog.json", false),
        ("file:///tmp/catalog.json", false),
        ("https:///nohost", false),
    ])
    func secureWebURL(url: String, expected: Bool) throws {
        let parsed = try #require(URL(string: url))
        #expect(parsed.isSecureWebURL == expected)
    }

    @Test func apiIsServedOverHTTPS() {
        #expect(HopperyAPI.baseURL.isSecureWebURL)
        #expect(!HopperyAPI.baseURL.isLocalHost)
    }
}
