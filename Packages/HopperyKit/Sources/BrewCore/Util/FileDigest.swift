//
//  FileDigest.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.08.26.
//

import CryptoKit
import Foundation

/// Lower-case hexadecimal SHA-256 digests of files and data.
public enum FileDigest {
    /// Hashes a file in 1 MiB chunks, so large archives never have to fit in memory. Checks for cancellation
    /// between chunks.
    public static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    public static func sha256Hex(of data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

extension Data {
    /// Lower-case hex SHA-256 of the data.
    public var sha256Hex: String { FileDigest.sha256Hex(of: self) }
}

extension String {
    /// Lower-case hex SHA-256 of the string's UTF-8 bytes, used for cache file names.
    public var sha256Hex: String { Data(utf8).sha256Hex }

    /// Trimmed, or nil when only whitespace remains.
    public var nonBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
