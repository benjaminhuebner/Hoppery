//
//  ANSI.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 07.07.26.
//

import Foundation

public enum ANSI {
    nonisolated(unsafe) private static let pattern = try! Regex(#"\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])"#)

    /// Removes ANSI/VT100 escape sequences (colors, cursor movement, OSC titles) and backspaces.
    public static func strip(_ s: String) -> String {
        guard s.contains("\u{1B}") || s.contains("\u{08}") else { return s }
        var out = s.replacing(pattern, with: "")
        while let r = out.range(of: "\u{08}") {
            if r.lowerBound > out.startIndex {
                out.removeSubrange(out.index(before: r.lowerBound)..<r.upperBound)
            } else {
                out.removeSubrange(r)
            }
        }
        return out
    }
}
