//
//  ZerobrewTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.10.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("zerobrew parsing")
struct ZerobrewParsingTests {
    @Test("zb --version")
    func version() {
        #expect(ZerobrewParsing.parseVersion("zb 0.2.1\n") == "0.2.1")
        #expect(ZerobrewParsing.parseVersion("zb 0.4.2") == "0.4.2")
        #expect(ZerobrewParsing.parseVersion("zb 0.4.0+dev") == "0.4.0+dev")
        #expect(ZerobrewParsing.parseVersion("error: unexpected argument") == nil)
    }

    @Test("Upgrade command gating (added in 0.3.0)", arguments: [
        ("0.2.1", false), ("0.2.9", false), ("0.3.0", true), ("0.4.2", true), ("0.4.0+dev", true), ("1.0", true),
    ])
    func upgradeGate(version: String, supported: Bool) {
        #expect(ZerobrewParsing.supportsUpgradeCommand(version) == supported)
    }

    @Test("zb list")
    func list() {
        #expect(ZerobrewParsing.parseList(Fixtures.zbListEmpty).isEmpty)
        let entries = ZerobrewParsing.parseList(Fixtures.zbList)
        #expect(entries == [
            .init(name: "jq", version: "1.8.1"),
            .init(name: "oniguruma", version: "6.9.10"),
            .init(name: "cask:1password-cli", version: "2.30.3"),
        ])
        #expect(ZerobrewParsing.parseList("Warning: something\njq 1.8.1\n") == [.init(name: "jq", version: "1.8.1")])
    }

    @Test("zb outdated --json")
    func outdated() throws {
        #expect(try ZerobrewParsing.parseOutdated("[]\n").isEmpty)
        let entries = try ZerobrewParsing.parseOutdated(Fixtures.zbOutdatedJSON)
        #expect(entries.map(\.name) == ["jq", "cask:1password-cli"])
        #expect(entries.first?.installedVersions == ["1.7.1"])
        #expect(entries.first?.currentVersion == "1.8.1")
        #expect(throws: BrewError.self) { try ZerobrewParsing.parseOutdated("==> All packages are up to date.") }
    }

    @Test("Keg names and identities")
    func identities() {
        #expect(ZerobrewParsing.kegName(token: "jq", kind: .formula) == "jq")
        #expect(ZerobrewParsing.kegName(token: "1password-cli", kind: .cask) == "cask:1password-cli")
        #expect(ZerobrewParsing.kegName(token: "cask:1password-cli", kind: .cask) == "cask:1password-cli")

        let cask = ZerobrewParsing.identity(forKegNamed: "cask:1password-cli")
        #expect(cask.appID == .cask("1password-cli"))
        #expect(cask.token == "1password-cli")
        #expect(cask.kind == .cask)
        #expect(ZerobrewParsing.identity(forKegNamed: "jq").appID == .formula("jq"))
    }
}

@Suite("zerobrew installer")
struct ZerobrewInstallerTests {
    @Test("SHA256SUMS parsing")
    func checksums() {
        let sums = ZerobrewInstaller.parseChecksums("""
        c58b0167df1da80f7daf65caf3815150b1eaf369991867da9fe087155e3f98dc  zb-darwin-arm64
        8dda57c208c829f73456a55a5c6cd154584e2b80179aaf063f30c4e8a0beab45 *zbx-darwin-arm64
        not-a-hash  zb-linux-x64
        """)
        #expect(sums == [
            "zb-darwin-arm64": "c58b0167df1da80f7daf65caf3815150b1eaf369991867da9fe087155e3f98dc",
            "zbx-darwin-arm64": "8dda57c208c829f73456a55a5c6cd154584e2b80179aaf063f30c4e8a0beab45",
        ])
    }

    @Test("Admin setup script quotes every path")
    func adminScript() {
        let installer = ZerobrewInstaller(executor: FakeExecutor([:]), root: "/opt/zero brew")
        let script = ZerobrewInstaller.adminSetupScript(directories: installer.requiredDirectories,
                                                        root: "/opt/zero brew", user: "jane doe")
        #expect(script == "/bin/mkdir -p '/opt/zero brew' '/opt/zero brew/store' '/opt/zero brew/db' '/opt/zero brew/cache' '/opt/zero brew/locks' '/opt/zero brew/bin' '/opt/zero brew/Cellar' && /usr/sbin/chown -R 'jane doe:staff' '/opt/zero brew'")
    }
}
