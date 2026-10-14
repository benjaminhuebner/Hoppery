//
//  SudoChain.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.10.26.
//

import BrewCore
import Foundation

/// Decides whether a password request comes from a `sudo` that Hoppery started.
///
/// The asking process must be hoppery-askpass (checked by the caller), its parent `/usr/bin/sudo` (SIP protects
/// that path), and some ancestor of that `sudo` must be Hoppery or HopperyAgent, validly signed by the same team
/// and running as the same user. A program that runs `sudo -A` with Hoppery's askpass itself is turned away: no
/// ancestor of its `sudo` is Hoppery.
///
/// So Hoppery never starts code nobody vouches for below itself: everything it runs is Homebrew, zerobrew or its
/// own scripts.
///
/// What this can't rule out: code that runs inside a process Hoppery started, such as a Homebrew installation
/// someone changed (its files belong to the user). That code could run `sudo` and get root, just as it could if the
/// person typed the password for it.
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
