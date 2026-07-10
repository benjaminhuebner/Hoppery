//
//  VersionComparator.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 10.07.26.
//

import Foundation

/// Version comparison compatible with Sparkle's `SUStandardVersionComparator`:
/// - numbers compare numerically (`1.10 > 1.9`)
/// - a trailing string part makes a version older (`1.0 > 1.0b1`)
/// - missing numeric components are padded (`1.0 == 1.0.0`)
/// - parsing stops at the first `-` (`1.0-beta == 1.0`), like Sparkle
///
/// Homebrew cask versions such as `"5.2.1,1234"` should be passed through `VersionComparator.marketing(_:)` first.
public enum VersionComparator {
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        var a = parts(of: lhs)
        var b = parts(of: rhs)
        pad(&a, &b)

        let n = min(a.count, b.count)
        for i in 0..<n {
            let result = compare(a[i], b[i])
            if result != .orderedSame { return result }
        }
        if a.count == b.count { return .orderedSame }

        let longerIsA = a.count > b.count
        let next = longerIsA ? a[n] : b[n]
        if case .string = next {
            // "1.0" vs "1.0b1": the shorter one is newer.
            return longerIsA ? .orderedAscending : .orderedDescending
        }
        return longerIsA ? .orderedDescending : .orderedAscending
    }

    /// Strips Homebrew's `,build` suffix and `_revision` from a version string: "5.2.1,1234" → "5.2.1".
    public static func marketing(_ version: String) -> String {
        var v = version
        if let comma = v.firstIndex(of: ",") { v = String(v[..<comma]) }
        if let underscore = v.lastIndex(of: "_"), v[v.index(after: underscore)...].allSatisfy(\.isNumber) {
            v = String(v[..<underscore])
        }
        return v
    }

    // MARK: Internals

    private enum Part: Equatable {
        case number(String)  // digits without leading zeros ("" = 0)
        case string(String)
        case separator
    }

    private enum CharKind { case number, string, separator }

    private static func kind(_ c: Character) -> CharKind {
        if c.isASCII && c.isNumber { return .number }
        if c == "." || c.isWhitespace || (c.isPunctuation && c != "-") || c.isSymbol { return .separator }
        return .string
    }

    private static func parts(of version: String) -> [Part] {
        var v = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dash = v.firstIndex(of: "-") { v = String(v[..<dash]) }
        if v.hasPrefix("v") || v.hasPrefix("V"), v.dropFirst().first?.isNumber == true { v.removeFirst() }

        var result: [Part] = []
        var current = ""
        var currentKind: CharKind?

        func flush() {
            guard let k = currentKind else { return }
            switch k {
            case .number:
                let trimmed = current.drop { $0 == "0" }
                result.append(.number(String(trimmed)))
            case .string: result.append(.string(current))
            case .separator: break
            }
            current = ""
            currentKind = nil
        }

        for c in v {
            let k = kind(c)
            if k == .separator {
                flush()
                result.append(.separator)
                continue
            }
            if k != currentKind { flush() }
            currentKind = k
            current.append(c)
        }
        flush()
        return result
    }
}
