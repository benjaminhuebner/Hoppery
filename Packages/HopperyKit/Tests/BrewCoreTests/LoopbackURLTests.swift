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
        ("http://127.0.0.1:8787/v1/health", true),
        ("http://localhost:8787/v1/catalog.json", true),
        ("http://[::1]:8787/", true),
        ("http://example.com/catalog.json", false),
        ("http://127.example.com/", false),
        ("http://192.168.1.10:8787/", false),
        ("file:///tmp/catalog.json", false),
        ("https:///nohost", false),
    ])
    func secureOrLoopback(url: String, expected: Bool) throws {
        let parsed = try #require(URL(string: url))
        #expect(parsed.isSecureOrLoopback == expected)
    }

    @Test func productionURLIsTheFallback() {
        // The test bundle has no HopperyAPIBaseURL key, so the default is production.
        #expect(HopperyAPI.defaultBaseURL == HopperyAPI.productionBaseURL)
    }
}
