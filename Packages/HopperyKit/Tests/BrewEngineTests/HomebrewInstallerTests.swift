//
//  HomebrewInstallerTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 31.10.26.
//

import BrewCore
@testable import BrewEngine
import CryptoKit
import Foundation
import Testing

/// The root-side scripts are parsed here (`sh -n`); the install script runs only with `/bin/cp` in place of
/// `installer`, as the current user.
@Suite("Homebrew installer")
struct HomebrewInstallerTests {
    private func assertParses(_ script: String) async throws {
        let directory = try TemporaryDirectory()
        let file = directory.url.appending(path: "script.sh")
        try Data(script.utf8).write(to: file)
        let result = try await ProcessRunner.run(ShellCommand(executable: "/bin/sh", arguments: ["-n", file.path]))
        #expect(result.succeeded, "sh -n failed: \(result.stderr)\n\(script)")
    }

    /// Runs `rootInstallScript` with `installer` replaced by a copy of what it would install to `log`.
    private func runInstallScript(package: URL, sha256: String, log: URL) async throws -> ProcessResult {
        let installer = "/usr/sbin/installer -pkg \"$pkg\" -target /"
        let script = HomebrewInstaller.rootInstallScript(package: package, sha256: sha256)
        try #require(script.contains(installer))
        let copying = script.replacingOccurrences(of: installer, with: "/bin/cp \"$pkg\" \(ShellCommand.quote(log.path))")
        try #require(!copying.contains("/usr/sbin/installer"))
        let file = log.deletingLastPathComponent().appending(path: "install.sh")
        try Data(copying.utf8).write(to: file)
        return try await ProcessRunner.run(ShellCommand(executable: "/bin/sh", arguments: [file.path]))
    }

    @Test("The root side installs only a copy whose SHA-256 it checked itself")
    func rootInstallScriptRuns() async throws {
        let directory = try TemporaryDirectory()
        let folder = directory.url.appending(path: "it's a folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = folder.appending(path: "Homebrew.pkg")
        let contents = Data("a package".utf8)
        try contents.write(to: package)
        let log = directory.url.appending(path: "installed.pkg")

        let wrong = try await runInstallScript(package: package, sha256: String(repeating: "0", count: 64), log: log)
        #expect(wrong.exitCode == 65)
        #expect(wrong.stderr.contains(HomebrewInstaller.changedInstallerLine))
        #expect(!FileManager.default.fileExists(atPath: log.path))

        let digest = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
        let right = try await runInstallScript(package: package, sha256: digest, log: log)
        #expect(right.exitCode == 0, "\(right.stderr)")
        #expect(try Data(contentsOf: log) == contents)
    }

    @Test("The command line tools' root script parses")
    func developerToolsScriptParses() async throws {
        try await assertParses(DeveloperTools.rootInstallScript)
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

    struct Signature: Sendable, CustomTestStringConvertible {
        var status: String
        var exitCode: Int32 = 0
        var trusted: Bool

        var output: String { "Package \"Homebrew.pkg\":\n   Status: \(status)\n" }
        var testDescription: String { "\(status) (exit \(exitCode))" }
    }

    @Test("Only a package signed by a trusted developer is installed", arguments: [
        Signature(status: "signed by a developer certificate issued by Apple for distribution", trusted: true),
        Signature(status: "no signature", trusted: false),
        Signature(status: "signed by untrusted certificate", trusted: false),
        Signature(status: "signed by a developer certificate issued by Apple for distribution", exitCode: 1, trusted: false),
    ])
    func trustedSignature(_ signature: Signature) {
        #expect(HomebrewInstaller.isTrusted(signature.output, exitCode: signature.exitCode) == signature.trusted)
    }
}
