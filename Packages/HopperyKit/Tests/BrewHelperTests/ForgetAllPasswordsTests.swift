//
//  ForgetAllPasswordsTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.10.26.
//

@testable import BrewCore
@testable import BrewHelper
import Foundation
import Testing

/// Uninstall Hoppery: the helper removes every kept password, for the app only.
@Suite("Helper: removing every password")
struct ForgetAllPasswordsTests {
    private let vault = PasswordVault(keychain: InMemoryPasswordKeychain())

    private func requests() -> HelperRequests {
        HelperRequests(
            vault: vault,
            chain: SudoChain(parent: { _ in nil }, executablePath: { _ in nil }, owner: { _ in nil }, isHoppery: { _ in false }),
            userName: { _ in "person" },
            verify: { _, _ throws(AccountCheck.Failure) in },
            runScript: { _ in .init(status: 0, output: "", errorOutput: "") }
        )
    }

    @Test func onlyTheAppRemovesThemAll() throws {
        // Two accounts on this Mac kept a password.
        try vault.store("first", for: 501)
        try vault.store("second", for: 502)

        for caller in [HopperyCode.agentIdentifier, HopperyCode.askpassIdentifier, nil] {
            let reply = requests().handle(.forgetAllPasswords, caller: caller, pid: 100, user: 501)
            #expect(reply.error != nil)
        }
        #expect(vault.hasPassword(for: 501) && vault.hasPassword(for: 502))

        let reply = requests().handle(.forgetAllPasswords, caller: HopperyCode.appIdentifier, pid: 100, user: 501)
        #expect(reply.error == nil && reply.hasPassword == false)
        #expect(!vault.hasPassword(for: 501) && !vault.hasPassword(for: 502))

        // Nothing left: still fine.
        #expect(requests().handle(.forgetAllPasswords, caller: HopperyCode.appIdentifier, pid: 100, user: 501).error == nil)
    }
}
