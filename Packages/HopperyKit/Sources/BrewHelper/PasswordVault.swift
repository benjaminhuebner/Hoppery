//
//  PasswordVault.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.10.26.
//

import BrewCore
import Foundation
import Security

/// The kept passwords: one item per account in the Mac's System keychain (`/Library/Keychains/System.keychain`),
/// which macOS encrypts and where only HopperyHelper may read the item (`SystemKeychain`). The item holds the password
/// under the account's number, no name and no other data.
///
/// The System keychain, not the user's own: the helper is a launchd daemon running as root outside any login
/// session, and HopperyAgent needs the password while Hoppery is closed. A daemon can only use the file-based System
/// keychain (TN3137); the login and data protection keychains belong to a session.
struct PasswordVault: Sendable {
    var keychain: any PasswordKeychain

    static let live = PasswordVault(keychain: SystemKeychain())

    func password(for user: uid_t) -> String? {
        guard let data = try? keychain.data(account: Self.account(user)),
              let password = String(data: data, encoding: .utf8), !password.isEmpty else { return nil }
        return password
    }

    func hasPassword(for user: uid_t) -> Bool { password(for: user) != nil }

    func store(_ password: String, for user: uid_t) throws {
        try keychain.set(Data(password.utf8), account: Self.account(user))
    }

    func remove(for user: uid_t) {
        try? keychain.remove(account: Self.account(user))
    }

    /// Removes every account's password (Uninstall Hoppery). What is already gone counts as removed.
    func removeAll() throws {
        try keychain.removeAll()
    }

    private static func account(_ user: uid_t) -> String { String(user) }
}

// MARK: - Keychain

/// Where the vault keeps its items: the System keychain, or a stand-in for tests.
protocol PasswordKeychain: Sendable {
    /// The item's secret, nil when there is none.
    func data(account: String) throws -> Data?
    /// Adds the item, replacing one that is there.
    func set(_ data: Data, account: String) throws
    func remove(account: String) throws
    /// Removes every item of the vault.
    func removeAll() throws
}

struct KeychainFailure: Error, CustomStringConvertible {
    let status: OSStatus

    var description: String {
        let text = SecCopyErrorMessageString(status, nil) as String?
        return "Keychain error \(status)" + (text.map { ": \($0)" } ?? "")
    }
}

/// Generic password items of Hoppery's helper in a file-based keychain: the System keychain, or (tests) a keychain
/// file of their own.
///
/// An item is added without an access list of its own, so macOS gives it the default one: the program that added it,
/// HopperyHelper, identified by its code signature (the same for every later version signed by the same team), may
/// read it without asking; any other program makes macOS ask an administrator first, and where nobody can be asked
/// it is refused. A changed password is written as a new item (`set` removes the old one first), so its access list
/// always names the helper that wrote it.
struct SystemKeychain: PasswordKeychain {
    /// The items' service name. Keychain Access shows them as "Hoppery" in the System keychain.
    static let service = PrivilegedHelper.passwordService
    static let label = "Hoppery"
    static let comment = "Kept by Hoppery’s helper so installing and updating apps doesn’t ask for your password. "
        + "To remove it, choose “Ask for my password” in Hoppery’s Settings → Permissions."

    /// A keychain file other than the System keychain (tests).
    var path: String?

    func data(account: String) throws -> Data? { try calls.data(account: account, path: path) }
    func set(_ data: Data, account: String) throws { try calls.set(data, account: account, path: path) }
    func remove(account: String) throws { try calls.remove(account: account, path: path) }
    func removeAll() throws { try calls.remove(account: nil, path: path) }

    /// The calls go through the protocol: the file-based keychain's functions are marked deprecated since macOS 10.10
    /// without a replacement for a daemon, and a deprecated witness is how Swift lets one use them without a warning
    /// at every call.
    private var calls: any FileKeychainCalls { DeprecatedFileKeychainCalls() }
}

private protocol FileKeychainCalls {
    func data(account: String, path: String?) throws -> Data?
    func set(_ data: Data, account: String, path: String?) throws
    func remove(account: String?, path: String?) throws
}

private struct DeprecatedFileKeychainCalls: FileKeychainCalls {
    @available(macOS, deprecated: 10.10, message: "The file-based keychain is the only one a daemon can use.")
    private func open(_ path: String?) throws -> SecKeychain {
        var keychain: SecKeychain?
        let status: OSStatus
        if let path {
            status = SecKeychainOpen(path, &keychain)
        } else {
            // A daemon has nobody to ask: a request that would need a dialog fails instead of waiting for one.
            SecKeychainSetUserInteractionAllowed(false)
            status = SecKeychainCopyDomainDefault(.system, &keychain)
        }
        guard status == errSecSuccess, let keychain else { throw KeychainFailure(status: status) }
        // Opening succeeds for a file that isn't there, and an item added "to" such a keychain lands in the
        // account's default keychain instead. So the keychain must exist and be the file that was meant, or nothing
        // is read or written.
        var state: SecKeychainStatus = 0
        let found = SecKeychainGetStatus(keychain, &state)
        guard found == errSecSuccess else { throw KeychainFailure(status: found) }
        var length = UInt32(PATH_MAX)
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let located = SecKeychainGetPath(keychain, &length, &buffer)
        guard located == errSecSuccess else { throw KeychainFailure(status: located) }
        let expected = path ?? PrivilegedHelper.passwordKeychain.path
        let actual = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard URL(fileURLWithPath: actual).resolvingSymlinksInPath().path
            == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path else {
            throw KeychainFailure(status: errSecNoSuchKeychain)
        }
        return keychain
    }

    @available(macOS, deprecated: 10.10)
    private func query(account: String?, in keychain: SecKeychain) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: SystemKeychain.service,
            kSecMatchSearchList: [keychain],
        ]
        if let account { query[kSecAttrAccount] = account }
        return query
    }

    @available(macOS, deprecated: 10.10)
    func data(account: String, path: String?) throws -> Data? {
        var query = query(account: account, in: try open(path))
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
        return result as? Data
    }

    @available(macOS, deprecated: 10.10)
    func set(_ data: Data, account: String, path: String?) throws {
        let keychain = try open(path)
        try remove(account: account, path: path)
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: SystemKeychain.service,
            kSecAttrAccount: account,
            kSecAttrLabel: SystemKeychain.label,
            kSecAttrComment: SystemKeychain.comment,
            kSecValueData: data,
            kSecUseKeychain: keychain,
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
    }

    @available(macOS, deprecated: 10.10)
    func remove(account: String?, path: String?) throws {
        var query = query(account: account, in: try open(path))
        // Every item of the service when no account is named.
        query[kSecMatchLimit] = kSecMatchLimitAll
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainFailure(status: status) }
    }
}
