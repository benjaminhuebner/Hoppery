//
//  HomebrewInstallerTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

/// The root-side scripts are only parsed here (`sh -n`), never executed.
@Suite("Homebrew installer")
struct HomebrewInstallerTests {
    private func assertParses(_ script: String) async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "script.sh")
        try Data(script.utf8).write(to: file)
        let result = try await ProcessRunner.run(ShellCommand(executable: "/bin/sh", arguments: ["-n", file.path]))
        #expect(result.succeeded, "sh -n failed: \(result.stderr)\n\(script)")
    }

    @Test("The root side installs its own re-hashed copy of Homebrew.pkg, never the user's file")
    func rootInstallScriptRechecksTheHash() async throws {
        let package = URL(fileURLWithPath: "/private/var/folders/x/Hoppery-1/it's $(id) `x`;rm/Homebrew.pkg")
        let digest = String(repeating: "ab", count: 32)
        let script = HomebrewInstaller.rootInstallScript(package: package, sha256: digest)
        try await assertParses(script)
        #expect(script.contains("/usr/bin/mktemp -d /private/tmp/hoppery-homebrew.XXXXXX"))
        #expect(script.contains("/bin/cat \(ShellCommand.quote(package.path)) > \"$pkg\""))
        #expect(script.contains("/usr/bin/shasum -a 256 \"$pkg\""))
        #expect(script.contains("= \(ShellCommand.quote(digest)) ]"))
        #expect(script.contains("/usr/sbin/installer -pkg \"$pkg\" -target /"))
        #expect(!script.contains("-pkg \(ShellCommand.quote(package.path))"))
        #expect(script.contains("/bin/rm -rf \"$dir\""))
    }

    @Test("Signature status comes from pkgutil's Status line")
    func signatureStatus() {
        let signed = """
        Package "Homebrew.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
        """
        #expect(HomebrewInstaller.signatureStatus(in: signed) == "signed by a developer certificate issued by Apple for distribution")
        #expect(HomebrewInstaller.signatureStatus(in: "Package \"x.pkg\":\n   Status: no signature\n") == "no signature")
        #expect(HomebrewInstaller.signatureStatus(in: "") == "")
    }
}
