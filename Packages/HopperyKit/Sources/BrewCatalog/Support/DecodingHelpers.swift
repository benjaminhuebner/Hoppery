//
//  DecodingHelpers.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.07.26.
//

import BrewCore
import Foundation

/// A coding key for keys that aren't known in advance, e.g. the artifact kind of a cask artifact.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

/// A string, or the strings inside an array. Anything else (objects, numbers, null) becomes empty.
struct StringList: Decodable, Hashable {
    var values: [String]

    init(from decoder: any Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let string = try? single.decode(String.self) {
            values = [string]
            return
        }
        values = []
        guard var list = try? decoder.unkeyedContainer() else { return }
        while !list.isAtEnd {
            if let string = try? list.decode(String.self) {
                values.append(string)
            } else if (try? list.decode(SkippedValue.self)) == nil {
                break
            }
        }
    }
}
