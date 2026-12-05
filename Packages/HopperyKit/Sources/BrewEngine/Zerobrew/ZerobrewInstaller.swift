//
//  ZerobrewInstaller.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 02.10.26.
//

import BrewCore
import Darwin
import Foundation

/// Installs and self-updates zerobrew the way its official installer does, without a shell pipeline:
/// release binaries verified against `SHA256SUMS`, installed to `~/.local/bin`, then `zb init`.
/// A working `zb` that is already installed (e.g. Homebrew's copy) is set up as is instead.
struct ZerobrewInstaller: Sendable {
    let executor: any CommandExecuting
    let root: String
    /// The other, still existing account that owns a path, if any (see `foreignOwner(of:)`). Injectable for tests.
    var foreignOwner: @Sendable (String) -> String? = { ZerobrewInstaller.foreignOwner(of: $0) }

    static let repository = "zerobrewhq/zerobrew"
    static let latestDownloadBase = "https://github.com/zerobrewhq/zerobrew/releases/latest/download/"
    static let binaries = ["zb", "zbx"]

    static var architectureSuffix: String { ShellEnvironment.isAppleSilicon ? "darwin-arm64" : "darwin-x64" }
    static var binDirectory: URL { ShellEnvironment.homeDirectory.appending(path: ".local/bin", directoryHint: .isDirectory) }
    static var zerobrewDirectory: URL { ShellEnvironment.homeDirectory.appending(path: ".zerobrew", directoryHint: .isDirectory) }

    /// Folders `zb init` needs; root and prefix are the same on macOS.
    var requiredDirectories: [String] {
        [root] + ["store", "db", "cache", "locks", "bin", "Cellar"].map { "\(root)/\($0)" }
    }

    // MARK: - Install

    /// - Parameter existingExecutable: a working `zb` to set up instead of downloading the latest release to
    ///   `~/.local/bin`, which would shadow it (e.g. Homebrew's copy).
    func install(existingExecutable: String?, reporter: OperationReporter) async throws {
        reporter.phase(String(localized: "Preparing zerobrew’s folders", bundle: #bundle))
        reporter.progress(0.02)
        try await prepareDirectories(reporter: reporter)

        let binDir: URL
        var version: String?
        if let existingExecutable {
            binDir = URL(fileURLWithPath: existingExecutable).deletingLastPathComponent()
            reporter.info(String(localized: "Using the zerobrew already installed at \(existingExecutable).",
                                 bundle: #bundle))
        } else {
            reporter.phase(String(localized: "Downloading zerobrew", bundle: #bundle))
            binDir = Self.binDirectory
            version = try await downloadAndInstallBinaries(into: binDir, progressRange: 0.1...0.8, reporter: reporter)
        }

        let zb = existingExecutable ?? binDir.appending(path: "zb").path
        reporter.phase(BrewOutputParser.Phase.settingUpZerobrew)
        reporter.progress(0.85)
        let extra = ["ZEROBREW_BIN": binDir.path, "ZEROBREW_DIR": Self.zerobrewDirectory.path]
        let command = ShellCommand(executable: zb, arguments: ["init"],
                                   environment: ZerobrewBackend.environment(root: root, extra: extra))
        try await StreamedCommand.run(command, executor: executor,
                                      parser: BrewOutputParser(tool: .zerobrew, activity: .maintenance),
                                      token: nil, reporter: reporter)
        reporter.info(String(localized: "zerobrew added a managed PATH block (between “# >>> zerobrew >>>” and “# <<< zerobrew <<<”) to your shell profile, so zb and the tools it installs work in Terminal.", bundle: #bundle))

        let check = try await executor.run(ShellCommand(executable: zb, arguments: ["--version"],
                                                        environment: ZerobrewBackend.environment(root: root)),
                                           timeout: .seconds(20))
        guard check.succeeded else {
            if let line = check.lastErrorLine { reporter.output(line, stream: .stderr) }
            throw BrewError.commandFailed(command: "zb --version", exitCode: check.exitCode,
                                          message: String(localized: "Couldn’t start zerobrew after installing it. Try again.", bundle: #bundle))
        }
        if let ready = ZerobrewParsing.parseVersion(check.stdout) ?? version {
            reporter.info(String(localized: "zerobrew \(ready) is ready.", bundle: #bundle))
        } else {
            reporter.info(String(localized: "zerobrew is ready.", bundle: #bundle))
        }
        reporter.progress(1)
    }

    /// Creates `/opt/zerobrew/…` owned by the user, asking for the password only when it is missing or unwritable.
    /// A zerobrew another account set up is never taken over (`chown -R` would lock that account out).
    func prepareDirectories(reporter: OperationReporter) async throws {
        let fm = FileManager.default
        for dir in requiredDirectories where fm.fileExists(atPath: dir) {
            if let name = foreignOwner(dir) {
                throw BrewError.commandFailed(command: "zb init", exitCode: 1,
                    message: String(localized: "Couldn’t set up zerobrew because \(root) belongs to the account “\(name)”. zerobrew works for one account per Mac. Use that account, or ask its owner to remove \(root).", bundle: #bundle))
            }
        }
        let needsAdmin = !fm.isDirectory(atPath: root) || !fm.isWritableFile(atPath: root)
            || requiredDirectories.contains { fm.fileExists(atPath: $0) && !fm.isWritableFile(atPath: $0) }
        if needsAdmin {
            try await AdminRunner.run(Self.adminSetupScript(directories: requiredDirectories, root: root, user: NSUserName()),
                                      prompt: String(localized: "Hoppery wants to set up zerobrew in \(root).",
                                                     bundle: #bundle), reporter: reporter)
        } else {
            for dir in requiredDirectories where !fm.fileExists(atPath: dir) {
                try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            }
        }
        guard fm.isWritableFile(atPath: root) else {
            throw BrewError.commandFailed(command: "mkdir", exitCode: 1, message: String(localized: "Couldn’t prepare \(root) for zerobrew. Try again.", bundle: #bundle))
        }
    }

    /// The name of the account that owns `path` when that is neither root nor the current user and the account
    /// still exists. Folders left behind by a deleted account may be taken over.
    static func foreignOwner(of path: String) -> String? {
        guard let owner = (try? FileManager.default.attributesOfItem(atPath: path))?[.ownerAccountID] as? NSNumber
        else { return nil }
        let uid = uid_t(owner.uint32Value)
        guard uid != 0, uid != getuid() else { return nil }
        var entry = passwd()
        var found: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 4096)
        return buffer.withUnsafeMutableBufferPointer { storage -> String? in
            guard getpwuid_r(uid, &entry, storage.baseAddress, storage.count, &found) == 0, found != nil,
                  let name = entry.pw_name else { return nil }
            return String(cString: name)
        }
    }

    static func adminSetupScript(directories: [String], root: String, user: String) -> String {
        "/bin/mkdir -p " + directories.map(ShellCommand.quote).joined(separator: " ")
            + " && /usr/sbin/chown -R " + ShellCommand.quote("\(user):staff") + " " + ShellCommand.quote(root)
    }

    // MARK: - Self-update

    /// Replaces the zb/zbx binaries when GitHub has a newer release. Copies installed by Homebrew are left to Homebrew.
    func selfUpdate(executableAt path: String, currentVersion: String?, reporter: OperationReporter) async throws {
        reporter.phase(String(localized: "Checking for zerobrew updates", bundle: #bundle))
        let release: GitHubRelease
        do {
            release = try await GitHubRelease.latest(repository: Self.repository)
        } catch let error where !error.isCancellation {
            reporter.info(String(localized: "Not checked for a newer zerobrew: \(error.brewMessage)", bundle: #bundle))
            return
        }
        guard let currentVersion else {
            reporter.info(String(localized: "The installed zerobrew version is unknown, so it isn’t updated.",
                                 bundle: #bundle))
            return
        }
        guard VersionComparator.isNewer(release.version, than: currentVersion) else {
            reporter.info(String(localized: "zerobrew \(currentVersion) is the latest version.", bundle: #bundle))
            return
        }
        let directory = Self.directory(of: path)
        if Self.isManagedByHomebrew(directory) {
            reporter.info(String(localized: "zerobrew \(release.version) is available. This copy is managed by Homebrew, so it updates with your Homebrew packages.", bundle: #bundle))
            return
        }
        guard FileManager.default.isWritableFile(atPath: directory.path) else {
            reporter.info(String(localized: "zerobrew \(release.version) is available, but \(directory.path) isn’t writable.", bundle: #bundle))
            return
        }
        reporter.phase(String(localized: "Updating zerobrew to \(release.version)", bundle: #bundle))
        reporter.info(String(localized: "Updating zerobrew from \(currentVersion) to \(release.version).",
                             bundle: #bundle))
        _ = try await downloadAndInstallBinaries(into: directory, release: release, progressRange: 0.05...0.8,
                                                 reporter: reporter)
    }

    /// Whether `selfUpdate` can replace the zb at `path`: not Homebrew's copy, and in a folder Hoppery can write.
    static func canSelfUpdate(executableAt path: String) -> Bool {
        let directory = directory(of: path)
        return !isManagedByHomebrew(directory) && FileManager.default.isWritableFile(atPath: directory.path)
    }

    /// The real folder of the zb at `path` (symlinks resolved).
    private static func directory(of path: String) -> URL {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().deletingLastPathComponent()
    }

    /// Homebrew's copy updates with the Homebrew packages.
    private static func isManagedByHomebrew(_ directory: URL) -> Bool {
        directory.path.hasPrefix("/opt/homebrew/") || directory.path.hasPrefix("/usr/local/")
    }

    // MARK: - Binaries

    /// Downloads zb and zbx for this Mac, verifies them against `SHA256SUMS` and installs them (0755, no quarantine).
    /// Returns the release version when known.
    @discardableResult
    func downloadAndInstallBinaries(into directory: URL, release knownRelease: GitHubRelease? = nil,
                                    progressRange: ClosedRange<Double>,
                                    reporter: OperationReporter) async throws -> String? {
        var release = knownRelease
        if release == nil {
            do {
                release = try await GitHubRelease.latest(repository: Self.repository)
            } catch let error where !error.isCancellation {
                reporter.info(String(localized: "Using zerobrew’s latest download links instead. \(error.brewMessage)",
                                     bundle: #bundle))
            }
        }

        let suffix = Self.architectureSuffix
        let names = Self.binaries.map { "\($0)-\(suffix)" }
        func url(for asset: String) throws -> URL {
            if let found = release?.asset(named: asset)?.browserDownloadURL { return found }
            guard let fallback = URL(string: Self.latestDownloadBase + asset) else { throw BrewError.notFound(asset) }
            return fallback
        }

        let workDir = try Downloader.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workDir) }

        let sumsData = try await Downloader.data(from: url(for: "SHA256SUMS"))
        let checksums = Self.parseChecksums(String(decoding: sumsData, as: UTF8.self))

        let sizes = names.map { release?.asset(named: $0)?.size ?? 0 }
        let totalSize = Double(max(sizes.reduce(0, +), 1))
        let throttle = ProgressThrottle()
        var completed: Double = 0
        let span = progressRange.upperBound - progressRange.lowerBound

        var downloaded: [(name: String, file: URL)] = []
        for (index, asset) in names.enumerated() {
            let source = try url(for: asset)
            let file = workDir.appending(path: asset)
            reporter.info(String(localized: "Downloading \(source.absoluteString)", bundle: #bundle))
            let base = completed
            let knownSize = Double(sizes[index])
            try await Downloader.download(from: source, to: file) { written, total in
                let size = knownSize > 0 ? knownSize : Double(total ?? 0)
                guard size > 0 else { return }
                let fraction = sizes.allSatisfy({ $0 > 0 })
                    ? (base + Double(written)) / totalSize
                    : (Double(index) + Double(written) / size) / Double(names.count)
                let value = progressRange.lowerBound + span * min(fraction, 1)
                if throttle.accept(value) { reporter.progress(value) }
            }
            completed += knownSize

            guard let expected = checksums[asset] else {
                throw BrewError.verificationFailed(String(localized: "Couldn’t verify \(asset) because SHA256SUMS has no entry for it.", bundle: #bundle))
            }
            try Downloader.verify(file, sha256: expected, name: asset)
            downloaded.append((Self.binaries[index], file))
        }
        reporter.info(String(localized: "Checksums match SHA256SUMS.", bundle: #bundle))

        reporter.phase(String(localized: "Installing zerobrew", bundle: #bundle))
        reporter.progress(progressRange.upperBound)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, file) in downloaded {
            try Self.installExecutable(file, as: directory.appending(path: name))
            reporter.info(String(localized: "Installed \(directory.appending(path: name).path)", bundle: #bundle))
        }
        return release?.version
    }

    /// `<sha256>  <file name>` lines → [file name: sha256].
    static func parseChecksums(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2 else { continue }
            let hash = parts[0].lowercased()
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            var name = String(parts[parts.count - 1])
            if name.hasPrefix("*") { name.removeFirst() }  // binary-mode marker
            result[name] = hash
        }
        return result
    }

    /// Clears quarantine, makes the file executable and moves it over `destination` atomically
    /// (a running zb keeps its old inode).
    static func installExecutable(_ file: URL, as destination: URL) throws {
        let fm = FileManager.default
        _ = file.withUnsafeFileSystemRepresentation { path in
            path.map { removexattr($0, "com.apple.quarantine", 0) }
        }
        let staging = destination.deletingLastPathComponent()
            .appending(path: ".\(destination.lastPathComponent).new-\(UUID().uuidString.prefix(8))")
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.copyItem(at: file, to: staging)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
        let status = staging.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return Int32(-1) }
                return rename(from, to)
            }
        }
        guard status == 0 else {
            let reason = String(cString: strerror(errno))
            try? fm.removeItem(at: staging)
            throw BrewError.commandFailed(command: "install", exitCode: 1,
                                          message: String(localized: "Couldn’t replace \(destination.path): \(reason).",
                                                          bundle: #bundle))
        }
    }
}
