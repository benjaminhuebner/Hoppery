//
//  PasswordVaultTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.10.26.
//

@testable import BrewCore
@testable import BrewHelper
import Foundation
import Security
import Synchronization
import Testing

/// Items kept in memory, for tests that are about who may ask the helper what.
final class InMemoryPasswordKeychain: PasswordKeychain {
    private let items = Mutex<[String: Data]>([:])

    var accounts: [String] { items.withLock { $0.keys.sorted() } }

    func data(account: String) throws -> Data? { items.withLock { $0[account] } }
    func set(_ data: Data, account: String) throws { items.withLock { $0[account] = data } }
    func remove(account: String) throws { items.withLock { $0[account] = nil } }
    func removeAll() throws { items.withLock { $0.removeAll() } }
}

/// `SystemKeychain` against a keychain file of the test's own (the same calls the helper makes on the System
/// keychain, which only root can write to). macOS adds a new keychain to the account's list; the test takes it out
/// again and deletes the file.
@Suite("Helper: keychain items", .serialized)
struct SystemKeychainTests {
    @Test func itemsAreAddedReplacedReadAndRemoved() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "brewvault-\(UUID().uuidString).keychain")
        let created = try TemporaryKeychain(path: file.path)
        defer { created.delete() }
        let keychain = SystemKeychain(path: file.path)

        #expect(try keychain.data(account: "501") == nil)
        try keychain.set(Data("first".utf8), account: "501")
        try keychain.set(Data("other".utf8), account: "502")
        #expect(try keychain.data(account: "501") == Data("first".utf8))

        // A changed password replaces the item.
        try keychain.set(Data("second".utf8), account: "501")
        #expect(try keychain.data(account: "501") == Data("second".utf8))
        #expect(try keychain.data(account: "502") == Data("other".utf8))

        try keychain.remove(account: "501")
        #expect(try keychain.data(account: "501") == nil)
        #expect(try keychain.data(account: "502") == Data("other".utf8))
        // Removing what isn't there is fine.
        try keychain.remove(account: "501")

        try keychain.set(Data("again".utf8), account: "501")
        try keychain.removeAll()
        #expect(try keychain.data(account: "501") == nil)
        #expect(try keychain.data(account: "502") == nil)
        try keychain.removeAll()
    }

    @Test func theVaultKeepsPasswordsInIt() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "brewvault-\(UUID().uuidString).keychain")
        let created = try TemporaryKeychain(path: file.path)
        defer { created.delete() }
        let vault = PasswordVault(keychain: SystemKeychain(path: file.path))

        try vault.store("pässword with ümlauts", for: 501)
        #expect(vault.password(for: 501) == "pässword with ümlauts")
        // What the file holds is not the password in plain text.
        let raw = try Data(contentsOf: file)
        #expect(raw.range(of: Data("pässword with ümlauts".utf8)) == nil)
        try vault.removeAll()
        #expect(!vault.hasPassword(for: 501))
    }

    /// The System keychain holds other items too (Wi-Fi passwords among them): removing takes only the vault's own
    /// service, also where another item has the same account.
    @Test func removingLeavesOtherServicesItems() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "brewvault-\(UUID().uuidString).keychain")
        let created = try TemporaryKeychain(path: file.path)
        defer { created.delete() }
        try created.addItem(service: "AirPort", account: "501")
        let keychain = SystemKeychain(path: file.path)

        try keychain.set(Data("first".utf8), account: "501")
        try keychain.remove(account: "501")
        #expect(try keychain.data(account: "501") == nil)
        #expect(created.hasItem(service: "AirPort", account: "501"))

        try keychain.set(Data("again".utf8), account: "501")
        try keychain.removeAll()
        #expect(try keychain.data(account: "501") == nil)
        #expect(created.hasItem(service: "AirPort", account: "501"))
    }

    /// macOS opens a keychain file that isn't there without complaint, and an item added to it would land in the
    /// account's default keychain. Only reading is tried here, which can't leave anything behind; adding goes through
    /// the same check first.
    @Test func aMissingKeychainIsAnErrorNotAnEmptyAnswer() {
        let keychain = SystemKeychain(path: "/nonexistent/brewvault.keychain")
        #expect(throws: KeychainFailure.self) { try keychain.data(account: "501") }
        #expect(throws: KeychainFailure.self) { try keychain.remove(account: "501") }
    }
}

/// A keychain file made for one test and deleted after it.
private struct TemporaryKeychain {
    private let calls: any TemporaryKeychainCalls = DeprecatedTemporaryKeychainCalls()
    let reference: SecKeychain

    init(path: String) throws {
        reference = try calls.create(path: path)
    }

    /// Adds a generic password of another service to this keychain.
    func addItem(service: String, account: String) throws {
        try calls.addItem(service: service, account: account, to: reference)
    }

    func hasItem(service: String, account: String) -> Bool {
        calls.hasItem(service: service, account: account, in: reference)
    }

    func delete() {
        calls.delete(reference)
    }
}

private protocol TemporaryKeychainCalls {
    func create(path: String) throws -> SecKeychain
    func addItem(service: String, account: String, to keychain: SecKeychain) throws
    func hasItem(service: String, account: String, in keychain: SecKeychain) -> Bool
    func delete(_ keychain: SecKeychain)
}

/// The file-based keychain's functions are deprecated; called through the protocol, they don't warn at every use.
private struct DeprecatedTemporaryKeychainCalls: TemporaryKeychainCalls {
    @available(macOS, deprecated: 10.10)
    func create(path: String) throws -> SecKeychain {
        var keychain: SecKeychain?
        let password = "test"
        let status = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain)
        guard status == errSecSuccess, let keychain else { throw KeychainFailure(status: status) }
        return keychain
    }

    @available(macOS, deprecated: 10.10)
    func addItem(service: String, account: String, to keychain: SecKeychain) throws {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: Data("other".utf8),
            kSecUseKeychain: keychain,
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
    }

    @available(macOS, deprecated: 10.10)
    func hasItem(service: String, account: String, in keychain: SecKeychain) -> Bool {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecMatchSearchList: [keychain],
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    @available(macOS, deprecated: 10.10)
    func delete(_ keychain: SecKeychain) {
        SecKeychainDelete(keychain)
    }
}
