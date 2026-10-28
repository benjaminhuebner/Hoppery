//
//  HomebrewInstaller.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.10.26.
//

import BrewCore
import Foundation

/// Installs Homebrew itself.
///
/// - Apple silicon: the official, signed `Homebrew.pkg` from the latest GitHub release, verified against the
///   SHA-256 digest GitHub publishes, installed with one administrator prompt. (The pkg supports Apple silicon only.)
/// - Intel: the official `install.sh` with `NONINTERACTIVE=1`; sudo asks through Hoppery's askpass dialog.
struct HomebrewInstaller: Sendable {
    let executor: any CommandExecuting

    static let repository = "Homebrew/brew"
    static let packageAssetName = "Homebrew.pkg"
    static let installScriptURL = URL(string: "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh")

    func installFromPackage(reporter: OperationReporter) async throws {
        reporter.phase("Checking for the latest Homebrew")
        let release = try await GitHubRelease.latest(repository: Self.repository)
        guard let asset = release.asset(named: Self.packageAssetName) else {
            throw BrewError.notFound("Homebrew’s installer")
        }
        guard let checksum = asset.sha256 else {
            throw BrewError.verificationFailed("Couldn’t verify Homebrew’s installer, so it wasn’t installed. Try again later.")
        }

        let workDir = try Downloader.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workDir) }
        let packageURL = workDir.appending(path: Self.packageAssetName)

        let sizeText = asset.size.map { " (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))" } ?? ""
        reporter.phase("Downloading Homebrew")
        reporter.progress(0)
        reporter.info("Downloading Homebrew \(release.version)\(sizeText) from \(asset.browserDownloadURL.absoluteString)")
        let throttle = ProgressThrottle()
        let expected = asset.size
        try await Downloader.download(from: asset.browserDownloadURL, to: packageURL) { written, total in
            guard let total = total ?? expected, total > 0 else { return }
            let fraction = Double(written) / Double(total) * 0.8
            if throttle.accept(fraction) { reporter.progress(fraction) }
        }

        reporter.phase("Verifying")
        reporter.progress(0.82)
        try Downloader.verify(packageURL, sha256: checksum, name: Self.packageAssetName)
        reporter.info("SHA-256 matches the digest published on GitHub (\(checksum.prefix(12))…).")
        try await checkSignature(of: packageURL, reporter: reporter)

        reporter.phase("Installing Homebrew")
        reporter.progress(0.85)
        // The checks above give quick, friendly errors; the root side checks again on its own copy.
        let script = Self.rootInstallScript(package: packageURL, sha256: checksum)
        let output = try await AdminRunner.run(script, prompt: "Hoppery wants to install Homebrew.", reporter: reporter)
        output.split(whereSeparator: \.isNewline).forEach { reporter.output(String($0)) }

        try await verifyInstallation(at: HomebrewBackend.appleSiliconLocation, reporter: reporter)
    }

    func installWithScript(reporter: OperationReporter) async throws {
        guard let scriptURL = Self.installScriptURL else { throw BrewError.notFound("Homebrew’s installer") }
        reporter.phase("Downloading the Homebrew installer")
        let workDir = try Downloader.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workDir) }
        let localScript = workDir.appending(path: "install.sh")
        try await Downloader.download(from: scriptURL, to: localScript)
        guard let head = try? String(contentsOf: localScript, encoding: .utf8), head.hasPrefix("#!/bin/bash") else {
            throw BrewError.verificationFailed("Couldn’t verify Homebrew’s installer, so it wasn’t run. Try again later.")
        }

        reporter.phase("Installing Homebrew")
        reporter.info("On an Intel Mac, Homebrew installs with its own script. This can take a while, especially when Apple’s command line tools are installed too.")
        var extra = ["NONINTERACTIVE": "1"]
        if let askpass = AskpassHelper.forSudo() { extra["SUDO_ASKPASS"] = askpass.path }
        let command = ShellCommand(executable: "/bin/bash", arguments: [localScript.path],
                                   environment: ShellEnvironment.base(extra: extra))
        try await StreamedCommand.run(command, executor: executor,
                                      parser: BrewOutputParser(tool: .homebrew, activity: .maintenance),
                                      token: nil, reporter: reporter)
        try await verifyInstallation(at: HomebrewBackend.intelLocation, reporter: reporter)
    }

    /// The root side of the install. The downloaded pkg sits in a folder the user can write to, and the password
    /// dialog can stay open for any amount of time, so root copies it to a folder only root can write to, checks
    /// the SHA-256 again on that copy and installs only the copy.
    /// - Parameter sha256: the published digest, already validated as 64 lowercase hex characters (`Asset.sha256`).
    static func rootInstallScript(package: URL, sha256: String) -> String {
        [
            "dir=$(/usr/bin/mktemp -d /private/tmp/hoppery-homebrew.XXXXXX) || exit 70",
            "pkg=\"$dir/Homebrew.pkg\"",
            "if /bin/cat \(ShellCommand.quote(package.path)) > \"$pkg\" && [ \"$(/usr/bin/shasum -a 256 \"$pkg\" | /usr/bin/cut -d ' ' -f 1)\" = \(ShellCommand.quote(sha256.lowercased())) ]; then",
            "  /usr/sbin/installer -pkg \"$pkg\" -target /; status=$?",
            "else",
            "  echo 'Couldn’t install Homebrew because its installer changed after it was checked. Try again.' >&2; status=65",
            "fi",
            "/bin/rm -rf \"$dir\"",
            "exit $status",
        ].joined(separator: "\n")
    }

    /// Logs `pkgutil --check-signature`; refuses a package that isn't signed by a trusted developer.
    private func checkSignature(of package: URL, reporter: OperationReporter) async throws {
        let command = ShellCommand(executable: "/usr/sbin/pkgutil", arguments: ["--check-signature", package.path])
        reporter.command(command.shortDisplayString)
        let result = try await executor.run(command, timeout: .seconds(60))
        result.stdout.split(whereSeparator: \.isNewline).prefix(6).forEach { reporter.output(String($0)) }
        let status = Self.signatureStatus(in: result.stdout)
        guard result.succeeded, status.hasPrefix("signed"), !status.localizedCaseInsensitiveContains("untrusted") else {
            throw BrewError.verificationFailed("Couldn’t install Homebrew because its installer isn’t signed by a trusted developer.")
        }
    }

    /// The `Status:` line of `pkgutil --check-signature`, e.g. "signed by a developer certificate issued by Apple for distribution".
    static func signatureStatus(in output: String) -> String {
        output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("Status:") }
            .map { $0.dropFirst("Status:".count).trimmingCharacters(in: .whitespaces) } ?? ""
    }

    private func verifyInstallation(at path: String, reporter: OperationReporter) async throws {
        reporter.phase("Finishing")
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw BrewError.commandFailed(command: "installer", exitCode: 0,
                                          message: "Couldn’t find Homebrew after installing it. Try again.")
        }
        let command = ShellCommand(executable: path, arguments: ["--version"], environment: HomebrewBackend.environment())
        let result = try await executor.run(command, timeout: .seconds(60))
        guard result.succeeded, let version = HomebrewBackend.parseVersion(result.stdout) else {
            if let line = result.lastErrorLine { reporter.output(line, stream: .stderr) }
            throw BrewError.commandFailed(command: "brew --version", exitCode: result.exitCode,
                                          message: "Couldn’t start Homebrew after installing it. Try again.")
        }
        reporter.info("Homebrew \(version) is ready.")
        reporter.progress(1)
    }
}
