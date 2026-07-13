//
//  CatalogDiskStore.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 13.07.26.
//

import Foundation

/// Validators and timestamps of a cached HTTP resource.
struct ResourceMeta: Codable, Sendable, Hashable {
    var url: URL
    var etag: String?
    var lastModified: String?
    /// Last time the server confirmed (200 or 304) this content.
    var fetchedAt: Date
}

/// Stores normalized payloads next to their HTTP validators: `<key>.meta` and `<key>.payload`, both JSON.
/// The raw download is never kept: a 304 response means the normalized payload is still current.
struct CatalogDiskStore: Sendable {
    let directory: URL

    func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func meta(_ key: String) -> ResourceMeta? {
        guard let data = try? Data(contentsOf: metaURL(key)) else { return nil }
        return try? JSONDecoder().decode(ResourceMeta.self, from: data)
    }

    func payload(_ key: String) -> Data? {
        try? Data(contentsOf: payloadURL(key), options: .mappedIfSafe)
    }

    func hasPayload(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: payloadURL(key).path)
    }

    /// Writes payload first, then meta, so a crash never leaves meta pointing at a missing payload.
    func write(_ key: String, meta: ResourceMeta, payload: Data) throws {
        ensureDirectory()
        try payload.write(to: payloadURL(key), options: .atomic)
        try JSONEncoder().encode(meta).write(to: metaURL(key), options: .atomic)
    }

    func writeMeta(_ key: String, meta: ResourceMeta) {
        ensureDirectory()
        try? JSONEncoder().encode(meta).write(to: metaURL(key), options: .atomic)
    }

    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: metaURL(key))
        try? FileManager.default.removeItem(at: payloadURL(key))
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
        ensureDirectory()
    }

    private func metaURL(_ key: String) -> URL { directory.appending(path: key + ".meta") }
    private func payloadURL(_ key: String) -> URL { directory.appending(path: key + ".payload") }
}

/// Encoding for cached payloads: plain JSON without key conversion reads the normalized catalog back fastest
/// (about half the time of a binary property list).
enum PayloadCodec {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}
