//
//  RepositoryScreenshotsTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.12.26.
//

@testable import BrewCatalog
import Testing

struct RepositoryScreenshotsTests {
    private func entry(_ path: String, size: Int = 300_000) -> GitHubClient.TreeEntry {
        GitHubClient.TreeEntry(path: path, type: "blob", size: size)
    }

    @Test func picksScreenshotsAndSkipsIconsTestsAndOtherLanguages() throws {
        let entries = [
            entry("Clipper/Assets.xcassets/AppIcon.appiconset/icon_512.png"),
            entry("docs/logo.png"),
            entry("ClipperTests/__Snapshots__/MainView.png"),
            entry("Clipper/Preview Content/Preview Assets.xcassets/screenshot.png"),
            entry("fastlane/screenshots/de-DE/1_main.png"),
            entry("fastlane/screenshots/en-US/2_settings.png"),
            entry("fastlane/screenshots/en-US/1_main.png"),
            entry("Screenshots/Screenshot 2.png"),
            entry("Screenshots/Screenshot 1.png"),
            entry("Screenshots/Screenshot-dark.png"),
            entry("docs/images/main-window.png"),
            entry("docs/images/architecture.png"),
            entry("Sources/Clipper/Resources/background.png"),
            entry("screenshots/tiny.png", size: 2_000),
            GitHubClient.TreeEntry(path: "screenshots", type: "tree", size: nil),
            entry("README.md"),
        ]
        let paths = RepositoryScreenshots.candidates(in: entries)
        #expect(paths.prefix(4) == ["fastlane/screenshots/en-US/1_main.png", "fastlane/screenshots/en-US/2_settings.png",
                                    "Screenshots/Screenshot 1.png", "Screenshots/Screenshot 2.png"])
        let dark = try #require(paths.firstIndex(of: "Screenshots/Screenshot-dark.png"))
        let light = try #require(paths.firstIndex(of: "Screenshots/Screenshot 2.png"))
        #expect(dark > light, "a dark copy after the light ones")
        #expect(paths.contains("docs/images/main-window.png"), "an app picture in the docs")
        for skipped in ["Clipper/Assets.xcassets/AppIcon.appiconset/icon_512.png", "docs/logo.png",
                        "ClipperTests/__Snapshots__/MainView.png",
                        "Clipper/Preview Content/Preview Assets.xcassets/screenshot.png",
                        "fastlane/screenshots/de-DE/1_main.png", "docs/images/architecture.png",
                        "Sources/Clipper/Resources/background.png", "screenshots/tiny.png", "README.md"] {
            #expect(!paths.contains(skipped), "\(skipped) is skipped")
        }
    }

    @Test func rawAddressesKeepSpacesAndFolders() {
        let repository = GitHubRepository(owner: "acme", name: "clipper")
        #expect(repository.rawFileURL("Screenshots/Screenshot 1.png")?.absoluteString
            == "https://raw.githubusercontent.com/acme/clipper/HEAD/Screenshots/Screenshot%201.png")
    }
}
