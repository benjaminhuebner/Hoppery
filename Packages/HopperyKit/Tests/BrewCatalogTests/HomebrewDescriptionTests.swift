//
//  HomebrewDescriptionTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.07.26.
//

@testable import BrewCatalog
import BrewCore
import Foundation
import Testing

/// Homebrew's `desc` is the subtitle of every app without a curated entry, and Hoppery never talks about prices or
/// licenses: the normalizer drops such words where they are only an adjective. The descriptions are Homebrew's own
/// unless a comment says otherwise.
@Suite("Homebrew descriptions without price or license words")
struct HomebrewDescriptionTests {
    @Test(arguments: [
        ("Open-source video editor", "Video editor"),
        ("Open source code editor", "Code editor"),
        ("Opensource screen recorder", "Screen recorder"),
        ("Free and open-source web browser", "Web browser"),
        ("Free & open source video player", "Video player"),
        ("100% free and open source clipboard manager", "Clipboard manager"),
        ("Free, open-source, and completely encrypted notes app", "Completely encrypted notes app"),
        ("Free, open source application for computer aided drafting in 2D", "Application for computer aided drafting in 2D"),
        ("Free/open-source library for nonlinear optimization", "Library for nonlinear optimization"),
        ("Free open-source molecular editor and visualization package", "Molecular editor and visualization package"),
        ("Open-source, cross-platform JavaScript runtime environment", "Cross-platform JavaScript runtime environment"),
        ("Free video downloader", "Video downloader"),
        ("Free, lightweight, scalable C++ library for FEM", "Lightweight, scalable C++ library for FEM"),
        ("Free and portable Eiffel tools and libraries", "Portable Eiffel tools and libraries"),
        ("Open source android assistant", "Android assistant"),
        ("Open-source macOS menu bar app", "macOS menu bar app"),
        ("free and open-source media player", "Media player"),
        ("Free app that makes your Internet safer", "App that makes your Internet safer"),
        // A rest that only names a variant says which one.
        ("Open-source edition of IntelliJ IDEA", "Community edition of IntelliJ IDEA"),
        ("Open-source edition of PyCharm", "Community edition of PyCharm"),
        ("Open source build of Lens Kubernetes IDE", "Community build of Lens Kubernetes IDE"),
        // A first word with a digit keeps its spelling.
        ("Open Source m3u, m3u8 player", "m3u, m3u8 player"),
        ("Freeware that manages and edits photos and videos", "App that manages and edits photos and videos"),
        ("Freeware screen saver", "Screen saver"),
        ("License free Wi-Fi, VPN, and Access Application for Organizations", "Wi-Fi, VPN, and Access Application for Organizations"),
        // License adjectives.
        ("BSD-style licensed readline alternative", "Readline alternative"),
        // "Free (GNU)": the name in brackets stays.
        ("Free (GNU) replacement for the Pico text editor", "GNU replacement for the Pico text editor"),
    ])
    func dropsLeadingPriceAndLicenseWords(desc: String, expected: String) {
        #expect(HomebrewNormalizer.plainDescription(desc) == expected)
    }

    /// Subtitles are in sentence case. A title-case rest gets it once its title-case first words are gone; names
    /// keep their capitals (the first word, "2D", "IDE"), and so does a rest that isn't title case.
    @Test(arguments: [
        ("Free and Open Source Video Editor", "Video editor"),
        ("Open Source Voxel Editor", "Voxel editor"),
        ("Open Source Multimedia Framework", "Multimedia framework"),
        ("Open Source Universal 2D Graphics Editor", "Universal 2D graphics editor"),
        ("Free Internet Radio", "Internet radio"),
        ("Open Source Kubernetes Marketplace", "Kubernetes marketplace"),
        ("Open-source AI-native IDE", "AI-native IDE"),
        ("Open Source, Google Zanzibar-inspired database", "Google Zanzibar-inspired database"),
    ])
    func titleCaseRestGetsSentenceCase(desc: String, expected: String) {
        #expect(HomebrewNormalizer.plainDescription(desc) == expected)
    }

    @Test(arguments: [
        // Among the comma-separated words a text starts with, with the comma and "and".
        ("Privacy-first, open-source platform for knowledge sharing and management", "Privacy-first platform for knowledge sharing and management"),
        ("Offline, open-source, document manager with tagging support", "Offline document manager with tagging support"),
        ("Modern, open-source, and free voice chat overlay for Discord", "Modern voice chat overlay for Discord"),
        ("Powerful, enterprise-ready, open source web server with automatic HTTPS", "Powerful, enterprise-ready web server with automatic HTTPS"),
        ("Distributed, open source, package manager for C/C++", "Distributed package manager for C/C++"),
        ("Secure and free password manager for all of your devices", "Secure password manager for all of your devices"),
        // Open source as an adjective further on.
        ("Bittorrent client based on the Azureus open source project", "Bittorrent client based on the Azureus project"),
        ("Graphical frontend of vrc-get, open source alternative to VRChat Package Manager", "Graphical frontend of vrc-get, alternative to VRChat Package Manager"),
        ("3D open-source Sonic the Hedgehog fangame built using a Doom Legacy port of Doom", "3D Sonic the Hedgehog fangame built using a Doom Legacy port of Doom"),
        ("CLI for headscale, an open-source implementation of the Tailscale control server", "CLI for headscale, an implementation of the Tailscale control server"),
        ("Client for an open source chat server", "Client for a chat server"),
        ("Catalogue of free and commercial native desktop applications", "Catalogue of native desktop applications"),
        // A run joined by "and" or "&" goes as a whole (made-up descriptions in Homebrew's usual phrasing).
        ("A free and open-source web browser", "A web browser"),
        ("Client for the free and open source Matrix network", "Client for the Matrix network"),
        ("An open source and free app for notes", "An app for notes"),
        // After a comma the run ended a list of adjectives and goes with its comma.
        ("High quality, portable, open source libm implementation", "High quality, portable libm implementation"),
        ("Cross platform, open source .NET development framework", "Cross platform .NET development framework"),
        // Hyphenated in capitals it is an adjective too; only unhyphenated "Open Source" is part of a name.
        ("Full-Featured Open-Source Framework for Image Processing", "Full-Featured Framework for Image Processing"),
        // License adjectives.
        ("OpenBSD freely-licensed SSH connectivity tools", "OpenBSD SSH connectivity tools"),
        ("Highly configurable GPL-licensed FTP server software", "Highly configurable FTP server software"),
        // A lone "free" after an adjective or an article.
        ("Powerful free data recovery utility", "Powerful data recovery utility"),
        ("Yet another free document preparation system", "Yet another document preparation system"),
        // A license named at the end.
        ("Morse code learning tool released under GPL", "Morse code learning tool"),
        ("Musical key detection for digital audio, GPL v3", "Musical key detection for digital audio"),
    ])
    func dropsPriceAndLicenseWordsInsideText(desc: String, expected: String) {
        #expect(HomebrewNormalizer.plainDescription(desc) == expected)
    }

    @Test(arguments: [
        "Free up disk space",
        "Free up RAM manually and automatically",
        "Free-to-play online poker",
        "FreeBSD compatibility tools",
        "Free Pascal: multi-architecture Pascal compiler",
        "Opener for links in the right browser",
        "Move and resize windows using keyboard shortcuts or snap areas.",
        // The OSINT term, not a license.
        "Open source intelligence and graphical link analysis tool",
        // What the app finds, not what it costs.
        "Search engine & manager for free stock images",
        // After a noun, free means "without".
        "Effort free video editing!",
        // Not before the thing it describes (made up).
        "Free to use screen recorder",
        // Next to an "and" whose other side stays, taking out one side would leave a dangling "and" (made up).
        "Editor for code and open source projects",
        "An open source and cross-platform editor",
        // A slash between names isn't "free/open-source".
        "Freetype / OpenGL bridge",
        // A license at the end that nothing introduces is part of the name.
        "Pragmatic C Software GPL Cver 2001",
        // Capitals inside a text: part of a name.
        "ProjectDiscovery's Open Source Tool Manager",
        // The license itself, only in a command line tool's text; without the adjective it would say nothing.
        "Official DirectX headers available under an open source license",
        // What the app does.
        "Music software license manager",
    ])
    func keepsOtherSensesAndNames(desc: String) {
        #expect(HomebrewNormalizer.plainDescription(desc) == desc)
    }

    @Test func emptyOrOnlyThoseWordsHasNoDescription() {
        #expect(HomebrewNormalizer.plainDescription("Free and open source") == nil)
        #expect(HomebrewNormalizer.plainDescription("Open-source") == nil)
        #expect(HomebrewNormalizer.plainDescription("   ") == nil)
        #expect(HomebrewNormalizer.plainDescription(nil) == nil)
    }

    @Test func decodedCasksAndFormulaeUseThePlainDescription() throws {
        let casks = try HomebrewNormalizer.decodeCasks(Data(#"""
        [{"token":"kdenlive","name":["Kdenlive"],"desc":"Free and open-source video editor","version":"25.08",
          "artifacts":[{"app":["Kdenlive.app"]}]}]
        """#.utf8))
        #expect(casks.packages.first?.desc == "Video editor")

        let formulae = try HomebrewNormalizer.decodeFormulae(Data(#"""
        [{"name":"node","desc":"Open-source, cross-platform JavaScript runtime environment",
          "versions":{"stable":"25.2.1"},"dependencies":[]}]
        """#.utf8))
        #expect(formulae.packages.first?.desc == "Cross-platform JavaScript runtime environment")
    }
}
