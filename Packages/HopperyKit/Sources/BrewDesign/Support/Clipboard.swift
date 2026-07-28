//
//  Clipboard.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.07.26.
//

import AppKit

public enum Clipboard {
    /// Replaces what is on the clipboard with `string`.
    public static func copy(_ string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }
}
