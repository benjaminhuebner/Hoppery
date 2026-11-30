//
//  SudoChain.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.10.26.
//

import BrewCore
import Foundation

/// Whether a password request comes from a `sudo` Hoppery started: the askpass's parent must be `/usr/bin/sudo` (SIP
/// protects it) with Hoppery or HopperyAgent (same team, same user) among its ancestors, so another program's
/// `sudo -A` with Hoppery's askpass is refused. It can't rule out code running inside a process Hoppery started, such
/// as a modified user-owned Homebrew.
struct SudoChain: Sendable {
    var parent: @Sendable (pid_t) -> pid_t?
    var executablePath: @Sendable (pid_t) -> String?
    var owner: @Sendable (pid_t) -> uid_t?
    /// Hoppery or HopperyAgent, signed by the helper's team.
    var isHoppery: @Sendable (pid_t) -> Bool

    static let sudoPath = "/usr/bin/sudo"

    func allowsPassword(forAskpass askpass: pid_t, user: uid_t) -> Bool {
        guard let sudo = parent(askpass), executablePath(sudo) == Self.sudoPath else { return false }
        for ancestor in ProcessTable.ancestors(of: sudo, parent: parent) where isHoppery(ancestor) {
            return owner(ancestor) == user
        }
        return false
    }

    /// The live process table and signature checks.
    static func live(team: String) -> SudoChain {
        let requirement = HopperyCode.requirement(
            team: team, identifiers: [HopperyCode.appIdentifier, HopperyCode.agentIdentifier])
        return SudoChain(
            parent: { ProcessTable.parent(of: $0) },
            executablePath: { ProcessTable.executablePath(of: $0) },
            owner: { ProcessTable.owner(of: $0) },
            isHoppery: { HopperyCode.process($0, satisfies: requirement) }
        )
    }
}
