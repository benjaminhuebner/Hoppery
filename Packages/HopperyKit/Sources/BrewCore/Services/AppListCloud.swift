//
//  AppListCloud.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 08.11.26.
//

import Foundation
import Security
import Synchronization

/// Each Mac's list of apps and taps (`MacAppList`, one entry per Mac) and the shared settings (`SyncedSettings`) in
/// the user's iCloud.
///
/// Backed by iCloud's key-value store rather than CloudKit: a list is a few kilobytes, the store holds 1 MB, and it
/// needs no container, schema or server setup.
public protocol AppListCloud: Sendable {
    /// The running copy is signed with the iCloud key-value storage entitlement (Debug builds aren't).
    var isAvailable: Bool { get }
    /// Someone is signed in to iCloud on this Mac.
    var isSignedIn: Bool { get }
    /// Every Mac's list, this one's included.
    func lists() -> [MacAppList]
    func save(_ list: MacAppList)
    func remove(id: String)
    /// Nil while none were saved.
    func settings() -> SyncedSettings?
    func saveSettings(_ settings: SyncedSettings)
    /// Yields when another Mac changed a list or the settings, or the iCloud account changed.
    func changes() -> AsyncStream<Void>
}

/// No iCloud: previews, tests, the agent and Debug builds.
public struct NoAppListCloud: AppListCloud {
    public init() {}
    public var isAvailable: Bool { false }
    public var isSignedIn: Bool { false }
    public func lists() -> [MacAppList] { [] }
    public func save(_ list: MacAppList) {}
    public func remove(id: String) {}
    public func settings() -> SyncedSettings? { nil }
    public func saveSettings(_ settings: SyncedSettings) {}
    public func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
}

/// Lists kept in memory: previews, tests and the DEBUG option `-debugCloudLists YES`.
public final class InMemoryAppListCloud: AppListCloud {
    private struct State {
        var lists: [String: MacAppList] = [:]
        var settings: SyncedSettings?
        var observers: [UUID: AsyncStream<Void>.Continuation] = [:]
    }

    private let state: Mutex<State>
    public let isSignedIn: Bool

    public init(_ lists: [MacAppList] = [], isSignedIn: Bool = true) {
        state = Mutex(State(lists: Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })))
        self.isSignedIn = isSignedIn
    }

    public var isAvailable: Bool { true }
    public func lists() -> [MacAppList] { state.withLock { Array($0.lists.values) } }
    public func save(_ list: MacAppList) { state.withLock { $0.lists[list.id] = list } }
    public func remove(id: String) { state.withLock { $0.lists[id] = nil } }
    public func settings() -> SyncedSettings? { state.withLock { $0.settings } }
    public func saveSettings(_ settings: SyncedSettings) { state.withLock { $0.settings = settings } }

    public func changes() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let id = UUID()
            state.withLock { $0.observers[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.state.withLock { $0.observers[id] = nil }
            }
        }
    }

    /// Another Mac saved `list` (tests).
    public func receive(_ list: MacAppList) {
        let observers = state.withLock { state in
            state.lists[list.id] = list
            return Array(state.observers.values)
        }
        observers.forEach { $0.yield() }
    }

    /// Another Mac saved `settings` (tests).
    public func receive(_ settings: SyncedSettings) {
        let observers = state.withLock { state in
            state.settings = settings
            return Array(state.observers.values)
        }
        observers.forEach { $0.yield() }
    }
}

/// iCloud's key-value store: one JSON value per Mac (`mac.<id>`) and one for the shared settings (`settings`).
public final class UbiquitousAppListCloud: AppListCloud {
    private static let keyPrefix = "mac."
    private static let settingsKey = "settings"
    /// Far below the store's 1 MB, so many Macs fit: a list of 300 apps is about 10 KB.
    private static let maximumListSize = 200_000

    public init() {}

    public var isAvailable: Bool { Self.isEntitled }

    private static let isEntitled: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let key = "com.apple.developer.ubiquity-kvstore-identifier" as CFString
        return SecTaskCopyValueForEntitlement(task, key, nil) != nil
    }()

    public var isSignedIn: Bool { FileManager.default.ubiquityIdentityToken != nil }

    public func lists() -> [MacAppList] {
        guard isAvailable else { return [] }
        return NSUbiquitousKeyValueStore.default.dictionaryRepresentation.compactMap { key, value in
            guard key.hasPrefix(Self.keyPrefix), let data = value as? Data else { return nil }
            return try? JSONDecoder.brew.decode(MacAppList.self, from: data)
        }
    }

    public func save(_ list: MacAppList) {
        guard isAvailable, let data = try? JSONEncoder.brew.encode(list), data.count <= Self.maximumListSize else { return }
        let store = NSUbiquitousKeyValueStore.default
        store.set(data, forKey: Self.keyPrefix + list.id)
        store.synchronize()
    }

    public func remove(id: String) {
        guard isAvailable else { return }
        let store = NSUbiquitousKeyValueStore.default
        store.removeObject(forKey: Self.keyPrefix + id)
        store.synchronize()
    }

    public func settings() -> SyncedSettings? {
        guard isAvailable, let data = NSUbiquitousKeyValueStore.default.data(forKey: Self.settingsKey) else { return nil }
        return try? JSONDecoder.brew.decode(SyncedSettings.self, from: data)
    }

    public func saveSettings(_ settings: SyncedSettings) {
        guard isAvailable, let data = try? JSONEncoder.brew.encode(settings) else { return }
        let store = NSUbiquitousKeyValueStore.default
        store.set(data, forKey: Self.settingsKey)
        store.synchronize()
    }

    public func changes() -> AsyncStream<Void> {
        guard isAvailable else { return AsyncStream { $0.finish() } }
        return AsyncStream { continuation in
            let center = NotificationCenter.default
            let observers = ObserverTokens([
                center.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                   object: nil, queue: nil) { _ in continuation.yield() },
                center.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: nil) { _ in
                    continuation.yield()
                },
            ])
            continuation.onTermination = { _ in observers.remove() }
            // Touching the store starts its download from iCloud; the change notification says when it arrived.
            NSUbiquitousKeyValueStore.default.synchronize()
        }
    }
}

/// Notification observers, removed together when the stream ends.
private final class ObserverTokens: @unchecked Sendable {
    private let tokens: [any NSObjectProtocol]
    init(_ tokens: [any NSObjectProtocol]) { self.tokens = tokens }
    func remove() { tokens.forEach(NotificationCenter.default.removeObserver) }
}
