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
    @Test func theHostWithoutItsWWW() throws {
        #expect(try #require(URL(string: "https://www.example.com/app")).hostWithoutWWW == "example.com")
        #expect(try #require(URL(string: "https://WWW.example.com")).hostWithoutWWW == "example.com")
        #expect(try #require(URL(string: "https://docs.example.com")).hostWithoutWWW == "docs.example.com")
        #expect(try #require(URL(string: "mailto:hello@example.com")).hostWithoutWWW == nil)
    }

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

    /// This Mac, the local network and every IP address literal, in any spelling the resolver accepts.
    @Test(arguments: [
        "https://localhost/", "https://127.1/", "https://2130706433/", "https://0x7f.1/", "https://LOCALHOST./",
        "https://x.localhost/", "https://nas.local/", "https://[fe80::1]/", "https://[::1]:8787/", "https://10.0.0.2/",
    ])
    func localHosts(url: String) throws {
        #expect(try #require(URL(string: url)).isLocalHost)
    }

    /// Public servers by name, also when the name starts like a local one or with digits.
    @Test(arguments: ["https://example.com/", "https://1password.com/", "https://localhost.example.com/"])
    func publicHosts(url: String) throws {
        #expect(try !#require(URL(string: url)).isLocalHost)
    }

    @Test func apiIsServedOverHTTPS() {
        #expect(HopperyAPI.baseURL.isSecureWebURL)
        #expect(!HopperyAPI.baseURL.isLocalHost)
    }
}
