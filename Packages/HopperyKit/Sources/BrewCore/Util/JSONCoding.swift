//
//  JSONCoding.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.07.26.
//

import Foundation

extension JSONDecoder {
    /// Dates as `BrewDate` reads them, the format used by all Hoppery JSON.
    public static var brew: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = BrewDate.parse(string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date: \(string)")
        }
        return decoder
    }
}

extension JSONEncoder {
    public static var brew: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

/// Dates in Hoppery JSON: an ISO 8601 date-time with seconds and a time zone (`2026-07-03T09:30:00Z`, `…+01:00` or
/// `…+0100`, fractional seconds allowed), or a plain date (`2026-07-03`, read as midnight UTC). Anything else is
/// refused, in particular a date-time without a time zone, which the formatters alone would read as midnight.
enum BrewDate {
    static func parse(_ string: String) -> Date? {
        guard isWellFormed(string) else { return nil }
        if string.utf8.count == 10 { return ISO8601DateFormatter.brewDateOnly.date(from: string) }
        return ISO8601DateFormatter.brewFractional.date(from: string) ?? ISO8601DateFormatter.brewPlain.date(from: string)
    }

    /// Checks shape and field ranges (a day past the month's end rolls over). `ISO8601DateFormatter` alone ignores a
    /// time it wasn't asked for, trailing text, a lower-case "z" and offsets like +25:00.
    static func isWellFormed(_ string: String) -> Bool {
        let bytes = Array(string.utf8)
        func number(at start: Int, digits: Int, in range: ClosedRange<Int>) -> Bool {
            guard start + digits <= bytes.count else { return false }
            var value = 0
            for byte in bytes[start..<(start + digits)] {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return false }
                value = value * 10 + Int(byte - UInt8(ascii: "0"))
            }
            return range.contains(value)
        }
        func byte(at index: Int, is character: Unicode.Scalar) -> Bool {
            index < bytes.count && bytes[index] == UInt8(ascii: character)
        }
        guard number(at: 0, digits: 4, in: 0...9999), byte(at: 4, is: "-"), number(at: 5, digits: 2, in: 1...12),
              byte(at: 7, is: "-"), number(at: 8, digits: 2, in: 1...31) else { return false }
        if bytes.count == 10 { return true }
        guard byte(at: 10, is: "T"), number(at: 11, digits: 2, in: 0...23), byte(at: 13, is: ":"),
              number(at: 14, digits: 2, in: 0...59), byte(at: 16, is: ":"), number(at: 17, digits: 2, in: 0...59)
        else { return false }
        var index = 19
        if byte(at: index, is: ".") {
            index += 1
            let start = index
            while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index]) { index += 1 }
            guard index > start else { return false }
        }
        if byte(at: index, is: "Z") { return index + 1 == bytes.count }
        guard byte(at: index, is: "+") || byte(at: index, is: "-"), number(at: index + 1, digits: 2, in: 0...23) else {
            return false
        }
        index += 3
        if byte(at: index, is: ":") { index += 1 }
        return number(at: index, digits: 2, in: 0...59) && index + 2 == bytes.count
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let brewFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let brewPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    nonisolated(unsafe) static let brewDateOnly: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()
}
