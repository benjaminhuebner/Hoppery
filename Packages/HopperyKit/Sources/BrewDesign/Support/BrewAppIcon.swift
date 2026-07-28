//
//  BrewAppIcon.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.07.26.
//

import AppKit

extension NSImage {
    /// Hoppery's icon from the app's own asset catalog. `NSApp.applicationIconImage` goes through the system icon
    /// cache, which can hand back an older icon for the same app path after the icon changed.
    @MainActor public static var brewAppIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }
}
