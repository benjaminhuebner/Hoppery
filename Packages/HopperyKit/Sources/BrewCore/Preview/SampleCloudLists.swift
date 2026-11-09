//
//  SampleCloudLists.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.11.26.
//

import Foundation

/// Two other Macs' lists "in iCloud", for previews and the DEBUG option `-debugCloudLists YES`.
public enum SampleCloudLists {
    public static var lists: [MacAppList] {
        [
            MacAppList(
                id: "sample-macbook-air",
                name: "Alex’s MacBook Air",
                updatedAt: .now.addingTimeInterval(-2 * 3600),
                list: AppList(
                    taps: [AppList.Tap(name: "nikitabobko/tap")],
                    entries: [.cask("firefox"), .cask("maccy"), .cask("visual-studio-code"), .cask("iterm2"),
                              .cask("rectangle"), .cask("spotify"), .cask("nikitabobko/tap/aerospace"),
                              .formula("wget")]
                ).text(header: [])
            ),
            MacAppList(
                id: "sample-studio",
                name: "Studio Mac",
                updatedAt: .now.addingTimeInterval(-21 * 24 * 3600),
                list: AppList(entries: [.cask("figma"), .cask("slack"), .cask("zoom")]).text(header: [])
            ),
        ]
    }
}
