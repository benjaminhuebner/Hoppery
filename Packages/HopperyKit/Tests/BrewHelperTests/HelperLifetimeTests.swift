//
//  HelperLifetimeTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.10.26.
//

@testable import BrewHelper
import Foundation
import Testing

/// The helper notices when Hoppery was replaced by a new version (`HelperLifetime`), so it can stop and launchd
/// starts the new copy.
@Suite struct HelperLifetimeTests {
    private func temporaryFile(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "helper-\(UUID().uuidString)")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func aReplacedOrRemovedFileCountsAsReplaced() throws {
        let file = try temporaryFile("old")
        defer { try? FileManager.default.removeItem(at: file) }
        let lifetime = HelperLifetime(executable: file.path)
        #expect(!lifetime.wasReplaced)

        // Written in place: the same file, not a new copy.
        try Data("old, touched".utf8).write(to: file, options: [])
        #expect(!lifetime.wasReplaced)

        // An update puts a new copy at the path (Finder's Replace, ditto, an installer): written beside it, then
        // renamed over it.
        try Data("new".utf8).write(to: file, options: .atomic)
        #expect(lifetime.wasReplaced)

        // Once replaced it stays replaced, so removal is checked by a lifetime that knows the new copy.
        let removed = HelperLifetime(executable: file.path)
        #expect(!removed.wasReplaced)
        try FileManager.default.removeItem(at: file)
        #expect(removed.wasReplaced, "gone counts too")
    }

    @Test func withoutAKnownFileNothingIsReplaced() {
        #expect(!HelperLifetime(executable: nil).wasReplaced)
        #expect(!HelperLifetime(executable: "/nonexistent/HopperyHelper").wasReplaced)
    }
}
