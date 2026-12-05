//
//  HomebrewBackend+Housekeeping.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 27.10.26.
//

import BrewCore
import Foundation

// MARK: - Cleanup
//
// `brew cleanup` removes old versions of installed formulae, stale and old downloads, old logs, broken links and old
// Portable Ruby copies; never an installed package. Its autoremove is off (`environment`). `--dry-run` changes nothing.

extension HomebrewBackend {
    public func cleanUp(automatic: Bool, reporter: OperationReporter) async throws -> CleanupResult? {
        let path = try requirePath()
        if automatic, Self.cleanupTurnedOff(prefix: HomebrewFilesystem.prefix(forBrewAt: path).path,
                                            home: ShellEnvironment.homeDirectory.path) {
            reporter.info(String(localized: "Homebrew is set not to clean up by itself (HOMEBREW_NO_INSTALL_CLEANUP), so Hoppery doesn’t either.", bundle: #bundle))
            return nil
        }
        reporter.phase(BrewOutputParser.Phase.cleaningUp)
        let result = try await runCollectingWaitingForLock(command(["cleanup"], at: path), reporter: reporter)
        let summary = HousekeepingOutput.homebrewCleanup(result.stdout + "\n" + result.stderr)
        // "Could not cleanup old kegs! Fix your permissions on: …" fails the command after the rest was removed:
        // what was freed counts, and the next health check looks at the permissions.
        guard result.succeeded || summary.removedItems > 0 else {
            throw Self.queryFailure(result, command: "brew cleanup")
        }
        return summary
    }

    public func cleanupEstimate() async -> Int64? {
        guard let path = executablePath,
              let result = try? await runQuery(command(["cleanup", "--dry-run"], at: path)), result.succeeded else {
            return nil
        }
        return HousekeepingOutput.homebrewCleanup(result.stdout).freedBytes
    }

    // MARK: - Dependencies nothing needs

    public func unneededDependencies() async throws -> [String] {
        let path = try requirePath()
        let result = try await runQuery(command(["autoremove", "--dry-run"], at: path))
        guard result.succeeded else { throw Self.queryFailure(result, command: "brew autoremove --dry-run") }
        return HousekeepingOutput.autoremoveCandidates(result.stdout)
    }

    /// Removes the formulae of `names` that Homebrew still calls unneeded now, by name, so nothing goes that the user
    /// didn't see in the list, even if Homebrew's list changed meanwhile.
    public func removeDependencies(_ names: [String], reporter: OperationReporter) async throws -> CleanupResult {
        let current = Set(try await unneededDependencies())
        let chosen = names.filter(current.contains)
        guard !chosen.isEmpty else { return CleanupResult(freedBytes: 0) }
        return try await uninstallFormulae(chosen, reporter: reporter)
    }

    /// `brew uninstall --formula a b c` with autoremove off; Homebrew still refuses one that something needs.
    func uninstallFormulae(_ names: [String], reporter: OperationReporter) async throws -> CleanupResult {
        let path = try requirePath()
        let tokens = try names.map(PackageToken.validated)
        let outcome = try await runWaitingForLock(command(["uninstall", "--formula"] + tokens, at: path, pty: true),
                                                  parser: { BrewOutputParser(tool: .homebrew, action: .uninstall) },
                                                  token: nil, reporter: reporter)
        return HousekeepingOutput.uninstalled(outcome.parser.recentLines)
    }

    /// The formulae `token` needs, read before it is removed: a formula's recorded runtime dependencies (the whole
    /// tree), a cask's `depends_on formula:` and theirs. Empty when Homebrew can't say; then only the package goes.
    func installedDependencies(of token: String, kind: PackageKind, at path: String) async -> Set<String> {
        guard let info = await dependencyInfo([token], kind: kind, at: path) else { return [] }
        switch kind {
        case .formula:
            return info.formulaDependencies
        case .cask:
            let direct = info.caskFormulaDependencies.compactMap { try? PackageToken.validated($0) }
            guard !direct.isEmpty else { return [] }
            let indirect = await dependencyInfo(direct, kind: .formula, at: path)?.formulaDependencies ?? []
            return Set(direct).union(indirect)
        }
    }

    private func dependencyInfo(_ tokens: [String], kind: PackageKind, at path: String) async -> DependencyInfo? {
        guard let result = try? await runQuery(command(["info", "--json=v2", Self.flag(for: kind)] + tokens, at: path)),
              result.succeeded else { return nil }
        return try? DependencyInfo.decode(result.stdout)
    }

    /// After a package was removed: removes the formulae in `dependencies` that Homebrew calls unneeded now
    /// (installed as a dependency, needed by nothing, not pinned), so a dependency something else or the user still
    /// uses stays, and so does an orphan from anything else. A failure here is noted, not reported as the removal's.
    func removeOrphanedDependencies(_ dependencies: Set<String>, of token: String, at path: String,
                                    reporter: OperationReporter) async {
        guard !Task.isCancelled, let candidates = try? await unneededDependencies() else { return }
        let orphaned = candidates.filter { dependencies.contains($0) || dependencies.contains(TapName.shortName($0)) }
        guard !orphaned.isEmpty, !Task.isCancelled else { return }
        reporter.phase(String(localized: "Removing what it needed", bundle: #bundle))
        reporter.info(String(localized: "Also removing what only \(TapName.shortName(token)) needed: \(orphaned.sentenceList).", bundle: #bundle))
        do {
            _ = try await uninstallFormulae(orphaned, reporter: reporter)
        } catch {
            // Homebrew's own lines, with the reason, are in the output above.
            reporter.info(String(localized: "Couldn’t remove them, so they stay installed.", bundle: #bundle))
        }
    }

    /// Whether the user told Homebrew not to clean up by itself: `HOMEBREW_NO_INSTALL_CLEANUP` in the environment
    /// or in one of the `brew.env` files `bin/brew` reads (later files win).
    static func cleanupTurnedOff(prefix: String, home: String,
                                 environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let key = "HOMEBREW_NO_INSTALL_CLEANUP"
        var value = environment[key]
        let userConfig = environment["XDG_CONFIG_HOME"].map { $0 + "/homebrew" }
            ?? environment["HOMEBREW_XDG_CONFIG_HOME"].map { $0 + "/homebrew" }
            ?? home + "/.homebrew"
        for file in ["/etc/homebrew/brew.env", prefix + "/etc/homebrew/brew.env", userConfig + "/brew.env"] {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix(key + "=") {
                value = String(line.dropFirst(key.count + 1))
            }
        }
        let trimmed = value?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t")) ?? ""
        return !trimmed.isEmpty
    }
}

/// The parts of `brew info --json=v2` that say what a package depends on.
struct DependencyInfo: Decodable {
    struct Formula: Decodable {
        struct Keg: Decodable {
            struct Dependency: Decodable {
                let fullName: String
                enum CodingKeys: String, CodingKey { case fullName = "full_name" }
            }
            let runtimeDependencies: [Dependency]
            enum CodingKeys: String, CodingKey { case runtimeDependencies = "runtime_dependencies" }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                runtimeDependencies = c.lenientArray(Dependency.self, forKey: .runtimeDependencies)
            }
        }
        let installed: [Keg]
        enum CodingKeys: String, CodingKey { case installed }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            installed = c.lenientArray(Keg.self, forKey: .installed)
        }
    }

    struct Cask: Decodable {
        struct DependsOn: Decodable {
            let formula: [String]
            enum CodingKeys: String, CodingKey { case formula }
            init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                formula = c.lenientArray(String.self, forKey: .formula)
            }
        }
        let dependsOn: DependsOn?
        enum CodingKeys: String, CodingKey { case dependsOn = "depends_on" }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            dependsOn = try? c.decodeIfPresent(DependsOn.self, forKey: .dependsOn)
        }
    }

    let formulae: [Formula]
    let casks: [Cask]

    enum CodingKeys: String, CodingKey { case formulae, casks }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formulae = c.lenientArray(Formula.self, forKey: .formulae)
        casks = c.lenientArray(Cask.self, forKey: .casks)
    }

    static func decode(_ text: String) throws -> DependencyInfo {
        try JSONDecoder.brew.decode(DependencyInfo.self, from: Data(HomebrewInfoResponse.jsonPayload(text).utf8))
    }

    /// Every runtime dependency of every installed version, by full and short name.
    var formulaDependencies: Set<String> {
        var names = Set<String>()
        for formula in formulae {
            for keg in formula.installed {
                for dependency in keg.runtimeDependencies {
                    names.insert(dependency.fullName)
                    names.insert(TapName.shortName(dependency.fullName))
                }
            }
        }
        return names
    }

    var caskFormulaDependencies: [String] {
        casks.flatMap { $0.dependsOn?.formula ?? [] }
    }
}
