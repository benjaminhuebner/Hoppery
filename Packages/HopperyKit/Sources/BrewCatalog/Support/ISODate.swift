//
//  ISODate.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.07.26.
//

import Foundation

/// Parses ISO 8601 timestamps, with or without fractional seconds, and plain dates.
enum ISODate {
    static func parse(_ string: String) -> Date? {
        if let date = try? Date(string, strategy: .iso8601) { return date }
        if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        if let date = try? Date(string, strategy: Date.ISO8601FormatStyle().year().month().day()) { return date }
        return nil
    }
}
