//
//  LenientDecoding.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 09.07.26.
//

import Foundation

// Decoding of JSON that Hoppery doesn't control (Homebrew's API, `brew` output, third-party catalogs): one odd
// entry is dropped instead of failing the whole document.

/// Decodes `Value`, or nil when the element is malformed.
public struct Lenient<Value: Decodable>: Decodable {
    public let value: Value?

    public init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// Consumes any JSON value. Used to step over array elements of an unexpected type.
public struct SkippedValue: Decodable {
    public init(from decoder: any Decoder) throws {}
}

extension KeyedDecodingContainer {
    /// The well-formed elements of an array, or an empty array when the key is missing or isn't an array.
    public func lenientArray<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T] {
        (try? decodeIfPresent([Lenient<T>].self, forKey: key))?.compactMap(\.value) ?? []
    }
}
