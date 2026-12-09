//
//  UninstallTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.09.26.
//

import BrewCore
import Foundation
import Testing
@testable import BrewUninstall

@Suite("Uninstall path validation")
struct UninstallPathValidatorTests {
    @Test func acceptsExistingPathsBelowAllowedRoots() throws {
        let box = try Sandbox()
        let cache = try box.folder("Library/Caches/com.example.app")
        let matches = try box.validator.resolve("~/Library/Caches/com.example.app")
        #expect(matches.map(\.url.path) == [Fixtures.realPath(cache)])
        #expect(matches.first?.requiresAdmin == false)
        #expect(try box.validator.resolve("~/Library/Caches/com.example.missing").isEmpty)
        // A trailing slash is tolerated.
        #expect(try box.validator.resolve("~/Library/Caches/com.example.app/").count == 1)
    }

    @Test func systemPathsRequireAdmin() throws {
        let box = try Sandbox()
        try box.file("LaunchDaemons/com.example.app.helper.plist", in: box.systemLibrary)
        let path = box.systemLibrary.path + "/LaunchDaemons/com.example.app.helper.plist"
        let match = try #require(try box.validator.resolve(path).first)
        #expect(match.requiresAdmin)
    }

    @Test func rejectsTraversal() throws {
        let box = try Sandbox()
        #expect(throws: UninstallPathError.traversal("~/Library/Caches/../../Documents")) {
            try box.validator.resolve("~/Library/Caches/../../Documents")
        }
        #expect(throws: UninstallPathError.traversal("~/Library/Caches/./x")) {
            try box.validator.resolve("~/Library/Caches/./x")
        }
    }

    @Test func rejectsMalformedPaths() throws {
        let box = try Sandbox()
        #expect(throws: UninstallPathError.doubleSlash("~/Library//Caches/x")) { try box.validator.resolve("~/Library//Caches/x") }
        #expect(throws: UninstallPathError.notAbsolute("Library/Caches/x")) { try box.validator.resolve("Library/Caches/x") }
        #expect(throws: UninstallPathError.notAbsolute("~root/Library/Caches/x")) { try box.validator.resolve("~root/Library/Caches/x") }
        #expect(throws: UninstallPathError.controlCharacters("~/Library/Caches/a\nb")) { try box.validator.resolve("~/Library/Caches/a\nb") }
        #expect(throws: UninstallPathError.controlCharacters("~/Library/Caches/a\u{0}b")) { try box.validator.resolve("~/Library/Caches/a\u{0}b") }
        #expect(throws: UninstallPathError.empty) { try box.validator.resolve("") }
    }

    @Test func neverTargetsARoot() throws {
        let box = try Sandbox()
        #expect(throws: UninstallPathError.isProtectedRoot("~/Library/Caches")) { try box.validator.resolve("~/Library/Caches") }
        #expect(throws: UninstallPathError.isProtectedRoot(box.systemLibrary.path + "/LaunchDaemons")) {
            try box.validator.resolve(box.systemLibrary.path + "/LaunchDaemons")
        }
    }

    @Test func rejectsPathsOutsideTheAllowlist() throws {
        let box = try Sandbox()
        try box.file("Documents/thesis.pages")
        #expect(throws: UninstallPathError.outsideAllowedLocations("~/Documents/thesis.pages")) {
            try box.validator.resolve("~/Documents/thesis.pages")
        }
        try box.folder("Library/Keychains")
        try box.file("Library/Keychains/login.keychain-db")
        #expect(throws: UninstallPathError.outsideAllowedLocations("~/Library/Keychains/login.keychain-db")) {
            try box.validator.resolve("~/Library/Keychains/login.keychain-db")
        }
        #expect(throws: UninstallPathError.outsideAllowedLocations("/etc/hosts")) { try box.validator.resolve("/etc/hosts") }
    }

    @Test func symlinkedParentCannotEscape() throws {
        let box = try Sandbox()
        let outside = box.root.appending(path: "outside")
        try box.file("secret.txt", in: outside)
        try FileManager.default.createSymbolicLink(at: box.home.appending(path: "Library/Caches/escape"), withDestinationURL: outside)
        #expect(throws: UninstallPathError.outsideAllowedLocations("~/Library/Caches/escape/secret.txt")) {
            try box.validator.resolve("~/Library/Caches/escape/secret.txt")
        }
    }

    @Test func symlinkAsLastComponentIsTheLinkItself() throws {
        let box = try Sandbox()
        let outside = box.root.appending(path: "outside")
        let link = box.home.appending(path: "Library/Caches/com.example.link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let match = try #require(try box.validator.resolve("~/Library/Caches/com.example.link").first)
        #expect(match.url.lastPathComponent == "com.example.link")
        #expect(FileProbe.isSymbolicLink(match.url.path))
    }

    @Test func globsExpandInLastComponentOnly() throws {
        let box = try Sandbox()
        for suffix in ["a", "b", "c"] { try box.file("Library/Preferences/ByHost/com.example.app.\(suffix).plist") }
        try box.file("Library/Preferences/ByHost/com.other.app.plist")
        let matches = try box.validator.resolve("~/Library/Preferences/ByHost/com.example.app.*.plist")
        #expect(matches.map(\.url.lastPathComponent) == ["com.example.app.a.plist", "com.example.app.b.plist", "com.example.app.c.plist"])

        #expect(throws: UninstallPathError.globNotInLastComponent("~/Library/*/com.example.app")) {
            try box.validator.resolve("~/Library/*/com.example.app")
        }
    }

    @Test func broadGlobsAreRejected() throws {
        let box = try Sandbox()
        let daemons = box.systemLibrary.path + "/LaunchDaemons/*.plist"
        for pattern in [
            "~/Library/Preferences/*", "~/Library/Caches/a*.b", daemons, "~/Library/LaunchAgents/*.plist",
            "~/Library/Saved Application State/*.savedState", "~/Library/Application Support/[A-Za-z]*",
            "~/Library/Group Containers/[A-Za-z0-9]*", "~/Library/LaunchAgents/[a-z0-9]*.plist",
            "~/Library/Caches/ab*cd", "~/Library/Caches/a*b*c*d*", "~/Library/Caches/\\c\\o\\m\\.*",
        ] {
            #expect(throws: UninstallPathError.globTooBroad(pattern)) { try box.validator.resolve(pattern) }
        }
        // Four literal characters in a row, ignoring the extension, are enough.
        #expect(try box.validator.resolve("~/Library/Preferences/ByHost/com.example.app.*.plist").isEmpty)
    }

    @Test func globsMustNameTheApp() throws {
        let box = try Sandbox()
        try box.file("Library/Caches/com.other.app.cache")
        try box.file("Library/Preferences/ByHost/com.example.app.0000.plist")
        let owner = UninstallOwnership(bundleIdentifier: "com.example.app", appName: "Example")
        #expect(throws: UninstallPathError.globTooBroad("~/Library/Caches/com.other.*")) {
            try box.validator.resolve("~/Library/Caches/com.other.*", owner: owner)
        }
        #expect(try box.validator.resolve("~/Library/Preferences/ByHost/com.example.app.*.plist", owner: owner).count == 1)
        #expect(try box.validator.resolve("~/Library/Caches/Example*", owner: owner).isEmpty)
    }

    @Test func audioPlugInsAndOtherSpecFoldersAreAllowed() throws {
        let box = try Sandbox()
        let driver = try box.folder("Audio/Plug-Ins/HAL/TonearmDriver.driver", in: box.systemLibrary)
        let hal = box.systemLibrary.path + "/Audio/Plug-Ins/HAL"
        let match = try #require(try box.validator.resolve(hal + "/TonearmDriver.driver").first)
        #expect(match.url.path == Fixtures.realPath(driver))
        #expect(match.requiresAdmin)
        #expect(throws: UninstallPathError.isProtectedRoot(hal)) { try box.validator.resolve(hal) }
        let sibling = box.systemLibrary.path + "/Audio/Plug-Ins/x"
        #expect(throws: UninstallPathError.outsideAllowedLocations(sibling)) { try box.validator.resolve(sibling) }

        try box.folder("Library/QuickLook/Example.qlgenerator")
        #expect(try box.validator.resolve("~/Library/QuickLook/Example.qlgenerator").first?.requiresAdmin == false)
    }

    @Test func globMatchesAreCapped() throws {
        let box = try Sandbox()
        for index in 0..<51 { try box.file("Library/Caches/com.example.many.\(index)") }
        #expect(throws: UninstallPathError.tooManyMatches("~/Library/Caches/com.example.many.*", count: 51, limit: 50)) {
            try box.validator.resolve("~/Library/Caches/com.example.many.*")
        }
        try FileManager.default.removeItem(at: box.home.appending(path: "Library/Caches/com.example.many.50"))
        #expect(try box.validator.resolve("~/Library/Caches/com.example.many.*").count == 50)
    }

    @Test func existingPathsWithBracketsAreLiteral() throws {
        let box = try Sandbox()
        let odd = try box.folder("Library/Application Support/Example [Beta]")
        let match = try box.validator.validateExisting(odd)
        #expect(match.url.lastPathComponent == "Example [Beta]")
    }
}

@Suite("Leftover scanning")
struct LeftoverScannerTests {
    /// The items' paths below the sandbox, sorted (the scan reports them with the sandbox's real path).
    private func relativePaths(_ items: [LeftoverItem], in box: Sandbox) -> [String] {
        let root = Fixtures.realPath(box.root) + "/"
        return items.map { $0.url.path.hasPrefix(root) ? String($0.url.path.dropFirst(root.count)) : $0.url.path }.sorted()
    }

    @Test func findsExactMatchesOnly() async throws {
        let box = try Sandbox()
        let id = "com.example.app"
        try box.folder("Library/Application Support/Example")
        try box.folder("Library/Application Support/com.example.app")
        try box.folder("Library/Application Support/com.example.application")
        try box.folder("Library/Application Support/Example Pro")
        try box.file("Library/Caches/com.example.app/Cache.db", contents: String(repeating: "c", count: 10_000))
        try box.file("Library/Preferences/com.example.app.plist")
        try box.file("Library/Preferences/com.example.app.extra.plist")
        try box.file("Library/Preferences/ByHost/com.example.app.0000-1111.plist")
        try box.folder("Library/Containers/com.example.app")
        try box.folder("Library/Group Containers/ABCDE12345.com.example.app")
        try box.folder("Library/Group Containers/group.com.example.apps")
        try box.folder("Library/Saved Application State/com.example.app.savedState")
        try box.file("Library/HTTPStorages/com.example.app.binarycookies")
        try box.file("Library/Cookies/com.example.app.binarycookies")
        try box.folder("Library/WebKit/com.example.app")
        try box.file("Library/LaunchAgents/com.example.app.updater.plist")
        try box.file("PrivilegedHelperTools/com.example.app.helper", in: box.systemLibrary)
        try box.file("LaunchDaemons/com.example.app.helper.plist", in: box.systemLibrary)

        let uuid = UUID().uuidString
        let container = try box.folder("Library/Containers/\(uuid)")
        let metadata = try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": "com.example.app"], format: .xml, options: 0)
        try metadata.write(to: container.appending(path: ".com.apple.containermanagerd.metadata.plist"))
        // The app's data in it: a container with nothing but the container manager's file is no leftover.
        try box.file("Library/Containers/\(uuid)/Data/Library/Preferences/com.example.app.plist")

        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary, isOtherApp: { _ in false })
        let items = await scanner.scan(bundleIdentifier: id, appName: "Example", declaredPaths: ["~/Library/Logs/Example Debug"])

        // Not "com.example.application", "Example Pro", "group.com.example.apps" or "com.example.app.extra.plist";
        // the declared path doesn't exist, so it isn't reported.
        #expect(relativePaths(items, in: box) == [
            "Library/LaunchDaemons/com.example.app.helper.plist",
            "Library/PrivilegedHelperTools/com.example.app.helper",
            "home/Library/Application Support/Example",
            "home/Library/Application Support/com.example.app",
            "home/Library/Caches/com.example.app",
            "home/Library/Containers/\(uuid)",
            "home/Library/Containers/com.example.app",
            "home/Library/Cookies/com.example.app.binarycookies",
            "home/Library/Group Containers/ABCDE12345.com.example.app",
            "home/Library/HTTPStorages/com.example.app.binarycookies",
            "home/Library/LaunchAgents/com.example.app.updater.plist",
            "home/Library/Preferences/ByHost/com.example.app.0000-1111.plist",
            "home/Library/Preferences/com.example.app.plist",
            "home/Library/Saved Application State/com.example.app.savedState",
            "home/Library/WebKit/com.example.app",
        ].sorted())

        let cache = try #require(items.first { $0.kind == .caches })
        #expect((cache.sizeBytes ?? 0) >= 10_000)
        #expect(items.first { $0.url.lastPathComponent == "com.example.app.helper" }?.requiresAdmin == true)
        #expect(items.first { $0.url.lastPathComponent == "com.example.app.helper" }?.kind == .privilegedHelper)
        #expect(items.filter { $0.url.path.hasSuffix("/Application Support/com.example.app") }.count == 1)
    }

    @Test func declaredPathsComeFirstAndNestedPathsCollapse() async throws {
        let box = try Sandbox()
        try box.file("Library/Application Support/Vendor/Example/data.json")
        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary, isOtherApp: { _ in false })
        let items = await scanner.scan(bundleIdentifier: "com.vendor.example", appName: "Example", declaredPaths: [
            "~/Library/Application Support/Vendor/Example",
            "~/Library/Application Support/Vendor/Example/data.json",
            "~/Documents/Example",
            "~/Library/Application Support/*",
        ])
        #expect(items.map(\.url.lastPathComponent) == ["Example"])
        #expect(items.first?.kind == .applicationSupport)
    }

    @Test func skipsItemsOfAnotherInstalledEdition() async throws {
        let box = try Sandbox()
        try box.file("Library/LaunchAgents/com.example.app.updater.plist")
        try box.file("Library/LaunchAgents/com.example.app.beta.updater.plist")
        try box.file("Library/Preferences/ByHost/com.example.app.0000-1111.plist")
        try box.file("Library/Preferences/ByHost/com.example.app.beta.0000-1111.plist")
        try box.folder("Library/Group Containers/ABCDE12345.com.example.app")
        try box.folder("Library/Group Containers/ABCDE12345.com.example.app.beta")
        try box.folder("Library/Application Scripts/com.example.app.widget.beta")
        try box.file("PrivilegedHelperTools/com.example.app.helper", in: box.systemLibrary)
        try box.file("PrivilegedHelperTools/com.example.app.beta.helper", in: box.systemLibrary)

        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary,
                                      isOtherApp: { $0 == "com.example.app.beta" })
        let items = await scanner.scan(bundleIdentifier: "com.example.app", appName: "Example", declaredPaths: [])
        // None of the beta's: its updater, ByHost preferences, group container, widget scripts and helper.
        #expect(relativePaths(items, in: box) == [
            "Library/PrivilegedHelperTools/com.example.app.helper",
            "home/Library/Group Containers/ABCDE12345.com.example.app",
            "home/Library/LaunchAgents/com.example.app.updater.plist",
            "home/Library/Preferences/ByHost/com.example.app.0000-1111.plist",
        ])
    }

    @Test func ignoresShortOrMissingIdentifiers() async throws {
        let box = try Sandbox()
        try box.folder("Library/Application Support/Go")
        let scanner = LeftoverScanner(homeDirectory: box.home, systemLibrary: box.systemLibrary, isOtherApp: { _ in false })
        #expect(await scanner.scan(bundleIdentifier: nil, appName: "Go", declaredPaths: []).isEmpty)
    }
}

@Suite("Leftover paths")
struct LeftoverPathTests {
    @Test func nestedPathsAreCollapsed() {
        let urls = ["/a/b", "/a/b/c", "/a/bc", "/a/b"].map { URL(fileURLWithPath: $0) }
        #expect(urls.removingNested(path: \.path).map(\.path) == ["/a/b", "/a/bc"])
    }
}
