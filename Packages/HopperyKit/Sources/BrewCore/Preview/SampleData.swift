//
//  SampleData.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 12.07.26.
//

import Foundation

/// Realistic fixtures for SwiftUI previews and tests. No network access needed.
public enum SampleData {
    static func brewOffers(_ token: String, kind: PackageKind, version: String, zerobrew: Bool = false) -> [SourceOffer] {
        var offers: [SourceOffer] = []
        if zerobrew {
            offers.append(SourceOffer(sourceID: .zerobrew, sourceKind: .zerobrew, sourceName: "zerobrew", token: token, kind: kind, version: version))
        }
        offers.append(SourceOffer(sourceID: .homebrew, sourceKind: .homebrew, sourceName: "Homebrew", token: token, kind: kind, version: version))
        return offers
    }

    static func cask(
        _ token: String, _ name: String, subtitle: String, summary: String, category: [AppCategory],
        developer: String, version: String, installs: Int, homepage: String, bundleID: String? = nil,
        autoUpdates: Bool = false, openSource: Bool? = nil, description: String? = nil, added: String? = nil
    ) -> CatalogApp {
        CatalogApp(
            id: .cask(token), kind: .cask, name: name, subtitle: subtitle, summary: summary,
            longDescription: description, developer: developer, homepage: URL(string: homepage), version: version,
            iconURL: HopperyAPI.caskFlowIconURL(token: token), categories: category,
            bundleIdentifier: bundleID, minimumSystemVersion: "13", autoUpdates: autoUpdates, isOpenSource: openSource,
            installs30d: installs, appArtifacts: ["\(name).app"],
            hasDeepUninstall: true, isCommandLine: false,
            addedDate: added.flatMap { ISO8601DateFormatter.brewDateOnly.date(from: $0) },
            declaredLeftovers: bundleID.map { ["~/Library/Preferences/\($0).plist", "~/Library/Caches/\($0)"] } ?? [],
            offers: brewOffers(token, kind: .cask, version: version)
        )
    }

    static func formula(_ token: String, subtitle: String, summary: String, category: [AppCategory], version: String,
                        installs: Int, homepage: String, license: String) -> CatalogApp {
        CatalogApp(
            id: .formula(token), kind: .formula, name: token, subtitle: subtitle, summary: summary,
            homepage: URL(string: homepage), version: version, categories: category, isOpenSource: true,
            license: license, installs30d: installs, isCommandLine: true,
            offers: brewOffers(token, kind: .formula, version: version, zerobrew: true)
        )
    }

    static let apps: [CatalogApp] = [
        cask("firefox", "Firefox", subtitle: "Web browser by Mozilla", summary: "Web browser",
             category: [.browsers], developer: "Mozilla", version: "160.0", installs: 12_654,
             homepage: "https://www.mozilla.org/firefox/", bundleID: "org.mozilla.firefox", autoUpdates: true, openSource: true,
             description: "Firefox is a web browser from the Mozilla Foundation.\n\nTracking protection is on by default, and extensions let you shape it to how you work."),
        cask("google-chrome", "Google Chrome", subtitle: "Google’s web browser", summary: "Web browser",
             category: [.browsers], developer: "Google", version: "142.0.7444.60", installs: 20_312,
             homepage: "https://www.google.com/chrome/", bundleID: "com.google.Chrome", autoUpdates: true),
        cask("visual-studio-code", "Visual Studio Code", subtitle: "Code editor with extensions", summary: "Code editor",
             category: [.developerTools], developer: "Microsoft", version: "1.106.0", installs: 25_480,
             homepage: "https://code.visualstudio.com/", bundleID: "com.microsoft.VSCode", autoUpdates: true, openSource: true),
        cask("iterm2", "iTerm2", subtitle: "Terminal emulator", summary: "Terminal emulator as alternative to Apple's Terminal app",
             category: [.developerTools], developer: "George Nachman", version: "3.6.6", installs: 9_870,
             homepage: "https://iterm2.com/", bundleID: "com.googlecode.iterm2", autoUpdates: true, openSource: true),
        cask("ghostty", "Ghostty", subtitle: "GPU-accelerated terminal", summary: "Terminal emulator that uses platform-native UI and GPU acceleration",
             category: [.developerTools], developer: "Mitchell Hashimoto", version: "1.2.3", installs: 11_204,
             homepage: "https://ghostty.org/", bundleID: "com.mitchellh.ghostty", autoUpdates: true, openSource: true, added: "2024-12-26"),
        cask("raycast", "Raycast", subtitle: "Launcher and command bar", summary: "Control your tools with a few keystrokes",
             category: [.productivity], developer: "Raycast Technologies", version: "1.104.0", installs: 14_022,
             homepage: "https://www.raycast.com/", bundleID: "com.raycast.macos", autoUpdates: true),
        cask("rectangle", "Rectangle", subtitle: "Snap windows with keys or drag", summary: "Move and resize windows using keyboard shortcuts or snap areas",
             category: [.utilities, .menuBar], developer: "Ryan Hanson", version: "0.92", installs: 10_118,
             homepage: "https://rectangleapp.com/", bundleID: "com.knollsoft.Rectangle", autoUpdates: true, openSource: true),
        cask("obsidian", "Obsidian", subtitle: "Notes in plain Markdown files", summary: "Knowledge base that works on top of a local folder of plain text Markdown files",
             category: [.writing, .productivity], developer: "Obsidian", version: "1.10.3", installs: 8_431,
             homepage: "https://obsidian.md/", bundleID: "md.obsidian", autoUpdates: true),
        cask("docker-desktop", "Docker Desktop", subtitle: "Containers on your Mac", summary: "App to build and share containerised applications and microservices",
             category: [.developerTools], developer: "Docker", version: "4.50.0", installs: 9_002,
             homepage: "https://www.docker.com/products/docker-desktop/", bundleID: "com.docker.docker", autoUpdates: true),
        cask("vlc", "VLC", subtitle: "Plays nearly every video format", summary: "Multimedia player",
             category: [.photoVideo, .entertainment], developer: "VideoLAN", version: "3.0.21", installs: 7_512,
             homepage: "https://www.videolan.org/vlc/", bundleID: "org.videolan.vlc", autoUpdates: true, openSource: true),
        cask("spotify", "Spotify", subtitle: "Music and podcasts", summary: "Music streaming service",
             category: [.musicAudio, .entertainment], developer: "Spotify", version: "1.2.74", installs: 8_955,
             homepage: "https://www.spotify.com/", bundleID: "com.spotify.client", autoUpdates: true),
        cask("slack", "Slack", subtitle: "Team chat and channels", summary: "Team communication and collaboration software",
             category: [.communication, .business], developer: "Slack Technologies", version: "4.47.59", installs: 6_220,
             homepage: "https://slack.com/", bundleID: "com.tinyspeck.slackmacgap", autoUpdates: true),
        cask("appcleaner", "AppCleaner", subtitle: "Remove apps and their files", summary: "Application uninstaller",
             category: [.utilities], developer: "FreeMacSoft", version: "3.7", installs: 4_310,
             homepage: "https://freemacsoft.net/appcleaner/", bundleID: "net.freemacsoft.AppCleaner", autoUpdates: true),
        cask("stats", "Stats", subtitle: "System monitor in the menu bar", summary: "System monitor for the menu bar",
             category: [.menuBar, .utilities], developer: "Serhiy Mytrovtsiy", version: "2.11.60", installs: 5_644,
             homepage: "https://github.com/exelban/stats", bundleID: "eu.exelban.Stats", autoUpdates: true, openSource: true),
        cask("maccy", "Maccy", subtitle: "Clipboard history", summary: "Lightweight clipboard manager",
             category: [.productivity, .menuBar], developer: "Alexey Rodionov", version: "2.6.1", installs: 4_980,
             homepage: "https://maccy.app/", bundleID: "org.p0deje.Maccy", autoUpdates: true, openSource: true, added: "2025-06-02"),
        cask("orbstack", "OrbStack", subtitle: "Docker and Linux on your Mac", summary: "Replacement for Docker Desktop",
             category: [.developerTools], developer: "Orbital Labs", version: "2.0.4", installs: 6_870,
             homepage: "https://orbstack.dev/", bundleID: "dev.kdrag0n.MacVirt", autoUpdates: true, added: "2025-09-14"),
        formula("wget", subtitle: "Download files from the web", summary: "Internet file retriever",
                category: [.networking], version: "1.25.0", installs: 41_200, homepage: "https://www.gnu.org/software/wget/", license: "GPL-3.0-or-later"),
        formula("jq", subtitle: "Slice and filter JSON", summary: "Lightweight and flexible command-line JSON processor",
                category: [.developerTools, .shell], version: "1.8.1", installs: 38_870, homepage: "https://jqlang.org/", license: "MIT"),
        formula("ripgrep", subtitle: "Search inside files", summary: "Search tool like grep and The Silver Searcher",
                category: [.shell, .developerTools], version: "15.1.0", installs: 22_400, homepage: "https://github.com/BurntSushi/ripgrep", license: "Unlicense OR MIT"),
        formula("node", subtitle: "JavaScript runtime", summary: "Cross-platform JavaScript runtime environment",
                category: [.languages], version: "25.2.0", installs: 52_100, homepage: "https://nodejs.org/", license: "MIT"),
        formula("ffmpeg", subtitle: "Convert audio and video", summary: "Play, record, convert, and stream select audio and video codecs",
                category: [.media], version: "8.0", installs: 33_640, homepage: "https://ffmpeg.org/", license: "GPL-2.0-or-later"),
    ]

    public static func app(_ token: String) -> CatalogApp {
        apps.first { $0.token == token } ?? apps[0]
    }

    static let stories: [FeaturedStory] = [
        FeaturedStory(id: "terminals", eyebrow: "", title: "A terminal for every taste",
                      body: "Ghostty and iTerm2 each make Terminal work more your way.",
                      appIDs: [.cask("ghostty"), .cask("iterm2")], tint: "#1F2A36"),
        FeaturedStory(id: "window-management", eyebrow: "", title: "Tidy windows in two keystrokes",
                      body: "Rectangle snaps windows to halves, thirds and corners.",
                      appIDs: [.cask("rectangle")], tint: "#2D4A3E"),
        FeaturedStory(id: "notes", eyebrow: "", title: "Notes that stay plain text",
                      body: "Obsidian keeps every note as a Markdown file in a folder you choose.",
                      appIDs: [.cask("obsidian")], tint: "#3A2E4F"),
    ]

    static let collections: [EditorialCollection] = [
        EditorialCollection(id: "essentials", title: "Mac Essentials", subtitle: "Small apps that fix everyday annoyances",
                            appIDs: [.cask("rectangle"), .cask("maccy"), .cask("stats"), .cask("appcleaner"), .cask("raycast")]),
        EditorialCollection(id: "developer-setup", title: "Set Up for Development", subtitle: "Editors, terminals and containers",
                            appIDs: [.cask("visual-studio-code"), .cask("ghostty"), .cask("iterm2"), .cask("orbstack"), .cask("docker-desktop")]),
        EditorialCollection(id: "cli-basics", title: "Command Line Basics", appIDs: [.formula("wget"), .formula("jq"), .formula("ripgrep"), .formula("node")],
                            requiresFormulae: true),
    ]

    static var snapshot: CatalogSnapshot {
        var categoryIndex: [AppCategory: [AppID]] = [:]
        for app in apps.sorted(by: { ($0.installs30d ?? 0) > ($1.installs30d ?? 0) }) {
            for category in app.categories { categoryIndex[category, default: []].append(app.id) }
        }
        let caskRanking = apps.filter { $0.kind == .cask }.sorted { ($0.installs30d ?? 0) > ($1.installs30d ?? 0) }
        let toolRanking = apps.filter { $0.kind == .formula }.sorted { ($0.installs30d ?? 0) > ($1.installs30d ?? 0) }
        func entries(_ list: [CatalogApp], growth: Bool = false) -> [AnalyticsEntry] {
            list.enumerated().map { index, app in
                AnalyticsEntry(id: app.id, rank: index + 1, count: app.installs30d ?? 0, growth: growth ? 2.4 - Double(index) * 0.1 : nil)
            }
        }
        var analytics: [ChartKind: [ChartPeriod: [AnalyticsEntry]]] = [:]
        for period in ChartPeriod.allCases {
            analytics[.topCasks, default: [:]][period] = entries(caskRanking)
            analytics[.topFormulae, default: [:]][period] = entries(toolRanking)
        }
        analytics[.trending] = [.days30: entries([app("orbstack"), app("ghostty"), app("maccy"), app("raycast")], growth: true)]
        return CatalogSnapshot(apps: Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) }), stories: stories,
                               collections: collections, categoryIndex: categoryIndex,
                               analytics: analytics, generatedAt: .now)
    }

    static let installed: [InstalledPackage] = [
        InstalledPackage(appID: .cask("firefox"), sourceID: .homebrew, token: "firefox", kind: .cask, installedVersion: "159.0.1",
                         appPath: URL(fileURLWithPath: "/Applications/Firefox.app"), bundleIdentifier: "org.mozilla.firefox"),
        InstalledPackage(appID: .cask("rectangle"), sourceID: .homebrew, token: "rectangle", kind: .cask, installedVersion: "0.92",
                         appPath: URL(fileURLWithPath: "/Applications/Rectangle.app"), bundleIdentifier: "com.knollsoft.Rectangle"),
        InstalledPackage(appID: .cask("iterm2"), sourceID: .homebrew, token: "iterm2", kind: .cask, installedVersion: "3.6.4",
                         appPath: URL(fileURLWithPath: "/Applications/iTerm.app"), bundleIdentifier: "com.googlecode.iterm2"),
        InstalledPackage(appID: .formula("jq"), sourceID: .zerobrew, token: "jq", kind: .formula, installedVersion: "1.8.0"),
    ]

    static let updates: [PendingUpdate] = [
        PendingUpdate(appID: .cask("firefox"), sourceID: .homebrew, token: "firefox", kind: .cask,
                      installedVersion: "159.0.1", availableVersion: "160.0", isSelfUpdating: true),
        PendingUpdate(appID: .cask("iterm2"), sourceID: .homebrew, token: "iterm2", kind: .cask,
                      installedVersion: "3.6.4", availableVersion: "3.6.6"),
        PendingUpdate(appID: .formula("jq"), sourceID: .zerobrew, token: "jq", kind: .formula,
                      installedVersion: "1.8.0", availableVersion: "1.8.1"),
    ]

    static let leftovers: [LeftoverItem] = [
        LeftoverItem(url: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Firefox"), kind: .applicationSupport, sizeBytes: 412_000_000),
        LeftoverItem(url: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/Firefox"), kind: .caches, sizeBytes: 96_000_000),
        LeftoverItem(url: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Preferences/org.mozilla.firefox.plist"), kind: .preferences, sizeBytes: 4_096),
        LeftoverItem(url: URL(fileURLWithPath: NSHomeDirectory() + "/Library/Saved Application State/org.mozilla.firefox.savedState"), kind: .savedState, sizeBytes: 22_000),
    ]

    /// Two taps a person added: one trusted, one not yet.
    public static let tapCatalog = TapCatalog(taps: [
        HomebrewTap(name: "acme/apps", remote: "https://github.com/acme/homebrew-apps", isTrusted: true,
                    caskTokens: ["acme/apps/lumen", "acme/apps/tonearm"]),
        HomebrewTap(name: "openai/tools", remote: "https://github.com/openai/homebrew-tools", isTrusted: false,
                    formulaNames: ["openai/tools/tart"], caskTokens: ["openai/tools/openai"]),
    ], refreshedAt: .now)
}
