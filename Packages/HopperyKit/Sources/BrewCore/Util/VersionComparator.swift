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

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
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

    /// Pads the leading numeric run of the shorter version with ".0" components.
    private static func pad(_ a: inout [Part], _ b: inout [Part]) {
        func leadingNumbers(_ p: [Part]) -> Int {
            var count = 0
            for part in p {
                switch part {
                case .number: count += 1
                case .separator: continue
                case .string: return count
                }
            }
            return count
        }
        func insertionIndex(_ p: [Part]) -> Int {
            // Index right after the last number in the leading numeric run.
            var idx = 0
            for (i, part) in p.enumerated() {
                switch part {
                case .number: idx = i + 1
                case .separator: continue
                case .string: return idx
                }
            }
            return idx
        }
        let na = leadingNumbers(a)
        let nb = leadingNumbers(b)
        guard na != nb, na > 0, nb > 0 else { return }
        if na < nb {
            let idx = insertionIndex(a)
            a.insert(contentsOf: Array(repeating: [Part.separator, .number("")], count: nb - na).flatMap { $0 }, at: idx)
        } else {
            let idx = insertionIndex(b)
            b.insert(contentsOf: Array(repeating: [Part.separator, .number("")], count: na - nb).flatMap { $0 }, at: idx)
        }
    }

    private static func compare(_ a: Part, _ b: Part) -> ComparisonResult {
        switch (a, b) {
        case let (.number(x), .number(y)):
            if x.count != y.count { return x.count < y.count ? .orderedAscending : .orderedDescending }
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case let (.string(x), .string(y)):
            return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
        case (.separator, .separator):
            return .orderedSame
        case (.string, _):
            return .orderedAscending
        case (_, .string):
            return .orderedDescending
        case (.number, .separator):
            return .orderedDescending
        case (.separator, .number):
            return .orderedAscending
        }
    }
}
