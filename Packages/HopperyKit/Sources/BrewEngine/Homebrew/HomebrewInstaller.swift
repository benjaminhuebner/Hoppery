//
//  HomebrewInstaller.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 28.10.26.
//

import BrewCore
import Foundation

/// Installs Homebrew: on Apple silicon the signed `Homebrew.pkg` from the latest GitHub release, checked against its
/// published SHA-256 (the pkg is Apple silicon only); on Intel `install.sh` with `NONINTERACTIVE=1` and askpass.
struct HomebrewInstaller: Sendable {
    let executor: any CommandExecuting

    static let repository = "Homebrew/brew"
    static let packageAssetName = "Homebrew.pkg"
    static let installScriptURL = URL(string: "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh")

    func installFromPackage(reporter: OperationReporter) async throws {
        reporter.phase(String(localized: "Checking for the latest Homebrew", bundle: #bundle))
        let release = try await GitHubRelease.latest(repository: Self.repository)
        guard let asset = release.asset(named: Self.packageAssetName) else {
            throw BrewError.notFound(Self.installerName)
        }
        guard let checksum = asset.sha256 else {
            throw BrewError.verificationFailed(String(localized: "Couldn’t verify Homebrew’s installer, so Homebrew wasn’t installed. Try again later.", bundle: #bundle))
        }

        let workDir = try Downloader.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workDir) }
        let packageURL = workDir.appending(path: Self.packageAssetName)

        reporter.phase(String(localized: "Downloading Homebrew", bundle: #bundle))
        reporter.progress(0)
        let source = asset.browserDownloadURL.absoluteString
        if let size = asset.size?.formatted(.byteCount(style: .file).locale(AppLocale.display)) {
            reporter.info(String(localized: "Downloading Homebrew \(release.version) (\(size)) from \(source)",
                                 bundle: #bundle))
        } else {
            reporter.info(String(localized: "Downloading Homebrew \(release.version) from \(source)", bundle: #bundle))
        }
        let throttle = ProgressThrottle()
        let expected = asset.size
        try await Downloader.download(from: asset.browserDownloadURL, to: packageURL) { written, total in
            guard let total = total ?? expected, total > 0 else { return }
            let fraction = Double(written) / Double(total) * 0.8
            if throttle.accept(fraction) { reporter.progress(fraction) }
        }

        reporter.phase(BrewOutputParser.Phase.verifying)
        reporter.progress(0.82)
        try Downloader.verify(packageURL, sha256: checksum, name: Self.packageAssetName)
        reporter.info(String(localized: "SHA-256 matches the digest published on GitHub (\(String(checksum.prefix(12)))…).", bundle: #bundle))
        try await checkSignature(of: packageURL, reporter: reporter)

        reporter.phase(String(localized: "Installing Homebrew", bundle: #bundle))
        reporter.progress(0.85)
        // The checks above give quick, friendly errors; the root side checks again on its own copy.
        let script = Self.rootInstallScript(package: packageURL, sha256: checksum)
        let output: String
        do {
            output = try await AdminRunner.run(script, prompt: String(localized: "Hoppery wants to install Homebrew.",
                                                                      bundle: #bundle),
                                               reporter: reporter)
        } catch BrewError.commandFailed(let command, let exitCode, let message, let detail)
                    where message == Self.changedInstallerLine {
            // The root script's own line is English; the user reads it in Hoppery's language.
            throw BrewError.commandFailed(
                command: command, exitCode: exitCode,
                message: String(localized: "Couldn’t install Homebrew because its installer changed after it was checked. Try again.", bundle: #bundle),
                detail: detail)
        }
        output.split(whereSeparator: \.isNewline).forEach { reporter.output(String($0)) }

        try await verifyInstallation(at: HomebrewBackend.appleSiliconLocation, reporter: reporter)
    }

    /// What `BrewError.notFound` names when the installer isn't there.
    static var installerName: String { String(localized: "Homebrew’s installer", bundle: #bundle) }

    func installWithScript(reporter: OperationReporter) async throws {
        guard let scriptURL = Self.installScriptURL else { throw BrewError.notFound(Self.installerName) }
        reporter.phase(String(localized: "Downloading the Homebrew installer", bundle: #bundle))
        let workDir = try Downloader.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workDir) }
        let localScript = workDir.appending(path: "install.sh")
        try await Downloader.download(from: scriptURL, to: localScript)
        guard let head = try? String(contentsOf: localScript, encoding: .utf8), head.hasPrefix("#!/bin/bash") else {
            throw BrewError.verificationFailed(String(localized: "Couldn’t verify Homebrew’s installer, so it wasn’t run. Try again later.", bundle: #bundle))
        }

        reporter.phase(String(localized: "Installing Homebrew", bundle: #bundle))
        reporter.info(String(localized: "On an Intel Mac, Homebrew installs with its own script. This can take a while, especially when Apple’s command line tools are installed too.", bundle: #bundle))
        var extra = ["NONINTERACTIVE": "1"]
        if let askpass = AskpassHelper.forSudo() { extra["SUDO_ASKPASS"] = askpass.path }
        let command = ShellCommand(executable: "/bin/bash", arguments: [localScript.path],
                                   environment: ShellEnvironment.base(extra: extra))
        try await StreamedCommand.run(command, executor: executor,
                                      parser: BrewOutputParser(tool: .homebrew, activity: .maintenance),
                                      token: nil, reporter: reporter)
        try await verifyInstallation(at: HomebrewBackend.intelLocation, reporter: reporter)
    }

    /// The line `rootInstallScript` prints when the copy no longer matches the checked one.
    static let changedInstallerLine =
        "Couldn’t install Homebrew because its installer changed after it was checked. Try again."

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
            "  echo '\(changedInstallerLine)' >&2; status=65",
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
        guard Self.isTrusted(result.stdout, exitCode: result.exitCode) else {
            throw BrewError.verificationFailed(String(localized: "Couldn’t install Homebrew because its installer isn’t signed by a trusted developer.", bundle: #bundle))
        }
    }

    /// Whether `pkgutil --check-signature` (its output and exit status) accepts the package as signed by a trusted
    /// developer.
    static func isTrusted(_ output: String, exitCode: Int32) -> Bool {
        let status = signatureStatus(in: output)
        return exitCode == 0 && status.hasPrefix("signed") && !status.localizedCaseInsensitiveContains("untrusted")
    }

    /// The `Status:` line of `pkgutil --check-signature`, e.g. "signed by a developer certificate issued by Apple for distribution".
    static func signatureStatus(in output: String) -> String {
        output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("Status:") }
            .map { $0.dropFirst("Status:".count).trimmingCharacters(in: .whitespaces) } ?? ""
    }

    private func verifyInstallation(at path: String, reporter: OperationReporter) async throws {
        reporter.phase(BrewOutputParser.Phase.finishing)
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw BrewError.commandFailed(command: "installer", exitCode: 0,
                                          message: String(localized: "Couldn’t find Homebrew after installing it. Try again.", bundle: #bundle))
        }
        let command = ShellCommand(executable: path, arguments: ["--version"], environment: HomebrewBackend.environment())
        let result = try await executor.run(command, timeout: .seconds(60))
        guard result.succeeded, let version = HomebrewBackend.parseVersion(result.stdout) else {
            if let line = result.lastErrorLine { reporter.output(line, stream: .stderr) }
            throw BrewError.commandFailed(command: "brew --version", exitCode: result.exitCode,
                                          message: String(localized: "Couldn’t start Homebrew after installing it. Try again.", bundle: #bundle))
        }
        reporter.info(String(localized: "Homebrew \(version) is ready.", bundle: #bundle))
        reporter.progress(1)
    }
}
