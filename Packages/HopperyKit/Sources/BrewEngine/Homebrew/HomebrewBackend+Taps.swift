//
//  HomebrewBackend+Taps.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 04.11.26.
//

import BrewCore
import Foundation

// MARK: - Third-party taps
// The JSON API covers only homebrew/core and homebrew/cask, so other taps come from `brew tap-info` and `brew info`.
// Homebrew loads a tap's packages only once it is trusted (never bypassed here), else they are listed by name only.

extension HomebrewBackend {
    /// `brew info` queries for tap packages that run at the same time.
    static let concurrentTapQueries = 3
    /// The longest `brew tap` may take: it clones a git repository.
    static let tapTimeout: Duration = .seconds(600)

    /// When the tap's git HEAD last moved (`.git/logs/HEAD`), else the repository folder's date. Reads file dates
    /// only, never runs git.
    static func lastChange(ofTapAt path: String) -> Date? {
        for candidate in [".git/logs/HEAD", ".git/HEAD", ""] {
            let url = URL(fileURLWithPath: path).appending(path: candidate)
            if let date = FileManager.default.modificationDate(atPath: url.path) { return date }
        }
        return nil
    }

    public func tapCatalog(previous: TapCatalog) async throws -> TapCatalog {
        let path = try requirePath()
        // Both only read; they run side by side (see `outdatedPackages`).
        async let trustRun = runQuery(command(["trust", "--json=v1"], at: path))
        let info = try await runQuery(command(["tap-info", "--json", "--installed"], at: path))
        guard info.succeeded, let listed = try? HomebrewTapInfo.decode(info.stdout) else {
            throw Self.queryFailure(info, command: "brew tap-info --json --installed")
        }
        // A Homebrew without tap trust has no `brew trust`; then every tap loads.
        let trustList = (try? await trustRun).flatMap { $0.succeeded ? try? HomebrewTrustList.decode($0.stdout) : nil }
        let trustedOneByOne = Set((trustList?.formulae ?? []) + (trustList?.casks ?? []))

        let taps = listed
            .filter { $0.installed && TapName.isValid($0.name) && !TapName.isCoreOrCask($0.name) }
            .map { info in
                // Only names of this tap in the form Homebrew uses for them (`user/repository/name`).
                let ownNames = { (names: [String]) in names.filter { TapName.ofPackage($0) == info.name } }
                let formulae = ownNames(info.formulaNames), casks = ownNames(info.caskTokens)
                return HomebrewTap(
                    name: info.name, remote: info.remote, isOfficial: info.official, isTrusted: info.trusted,
                    formulaNames: formulae, caskTokens: casks,
                    trustedPackages: (formulae + casks).map { $0.lowercased() }.filter(trustedOneByOne.contains),
                    lastChange: info.path.flatMap(Self.lastChange(ofTapAt:))
                )
            }
            .sorted { $0.name < $1.name }
        let details = await packageDetails(of: taps, previous: previous, at: path)
        return TapCatalog(taps: taps, details: details, refreshedAt: .now)
    }

    /// One `brew info --json=v2` document per tap and kind, for the packages Homebrew trusts. A query that fails
    /// (a package that doesn't load, a lock that didn't go away) keeps the document read before.
    private func packageDetails(of taps: [HomebrewTap], previous: TapCatalog, at path: String) async -> [String: Data] {
        struct Query: Sendable {
            let key: String
            let kind: PackageKind
            let tokens: [String]
        }
        var queries: [Query] = []
        for tap in taps {
            for kind in [PackageKind.cask, .formula] {
                let names = kind == .cask ? tap.caskTokens : tap.formulaNames
                let tokens = names.filter { tap.trusts($0) && (try? PackageToken.validated($0)) == $0 }
                guard !tokens.isEmpty else { continue }
                queries.append(Query(key: TapCatalog.detailsKey(tap: tap.name, kind: kind), kind: kind, tokens: tokens))
            }
        }
        return await withTaskGroup(of: (String, Data?).self) { group -> [String: Data] in
            var queue = queries[...]
            var out: [String: Data] = [:]
            func start(_ query: Query) {
                group.addTask { (query.key, await self.packageInfo(query.tokens, kind: query.kind, at: path)) }
            }
            for _ in 0..<Self.concurrentTapQueries {
                guard let query = queue.popFirst() else { break }
                start(query)
            }
            while let (key, data) = await group.next() {
                if let data = data ?? previous.details[key] { out[key] = data }
                if let query = queue.popFirst() { start(query) }
            }
            return out
        }
    }

    /// What `brew info --json=v2` prints for `tokens` (full names of one kind), or nil when it couldn't.
    private func packageInfo(_ tokens: [String], kind: PackageKind, at path: String) async -> Data? {
        guard let result = try? await runQuery(command(["info", "--json=v2", Self.flag(for: kind)] + tokens, at: path)),
              result.succeeded, (try? HomebrewInfoResponse.decode(result.stdout)) != nil else { return nil }
        return Data(HomebrewInfoResponse.jsonPayload(result.stdout).utf8)
    }

    public func untrustedTap(of token: String, kind: PackageKind) async -> String? {
        guard let tap = TapName.ofPackage(token), !TapName.isOfficial(tap),
              (try? PackageToken.validated(token)) == token, let path = executablePath else { return nil }
        guard let result = try? await runQuery(command(["info", "--json=v2", Self.flag(for: kind), token], at: path)),
              !result.succeeded else { return nil }
        let lines = (result.stderr + "\n" + result.stdout).split(whereSeparator: \.isNewline).map(String.init)
        return lines.lazy.compactMap(BrewOutputParser.refusedTap(in:)).first
    }

    /// Fails with `TapTrust.refusal` before a package from an untrusted tap is installed, so the model can ask the
    /// user first. Homebrew itself would install a package named by its full name and trust it on the way.
    func requireTrust(for token: String, kind: PackageKind) async throws {
        guard let tap = await untrustedTap(of: token, kind: kind) else { return }
        throw BrewError.commandFailed(command: "brew info --json=v2 \(Self.flag(for: kind)) \(token)", exitCode: 1,
                                      message: TapTrust.refusal(tap: tap))
    }

    public func addTap(_ tap: TapReference, reporter: OperationReporter) async throws {
        guard TapName.isValid(tap.name) else {
            throw BrewError.unsupported(String(localized: "Couldn’t add “\(tap.name)” because it isn’t a source name. Enter a name like acme/apps.", bundle: #bundle))
        }
        guard !TapName.isCoreOrCask(tap.name) else {
            throw BrewError.unsupported(String(localized: "Couldn’t add it because Homebrew’s own apps and tools are already in Hoppery.", bundle: #bundle))
        }
        if let remote = tap.remote, remote.hasPrefix("-") || remote.contains(where: \.isWhitespace) {
            throw BrewError.unsupported(String(localized: "Couldn’t add the source because “\(remote)” isn’t a valid address.", bundle: #bundle))
        }
        let path = try requirePath()
        let tapCommand = command(["tap", tap.name] + (tap.remote.map { [$0] } ?? []), at: path)
        reporter.phase(String(localized: "Adding \(tap.name)", bundle: #bundle))
        reporter.command(tapCommand.shortDisplayString)
        // Homebrew runs git with `GIT_TERMINAL_PROMPT=0`, so a private or missing repository fails instead of waiting.
        let result = try await runQuery(tapCommand, timeout: Self.tapTimeout)
        guard !result.succeeded else { return }
        let output = (result.stderr + "\n" + result.stdout).lowercased()
        if output.contains("repository not found") || output.contains("could not read username")
            || (output.contains("fatal: repository") && output.contains("not found")) {
            throw BrewError.commandFailed(
                command: tapCommand.shortDisplayString, exitCode: result.exitCode,
                message: String(localized: "Couldn’t find a source at \(tap.displayRemote). Check the name, and that the source is public.", bundle: #bundle))
        }
        throw Self.queryFailure(result, command: tapCommand.shortDisplayString)
    }

    public func removeTap(_ name: String, reporter: OperationReporter) async throws {
        guard TapName.isValid(name), !TapName.isCoreOrCask(name) else {
            throw BrewError.unsupported(String(localized: "Couldn’t remove “\(name)” here.", bundle: #bundle))
        }
        let path = try requirePath()
        // Never `--force`, which uninstalls the tap's packages first. Without it and without a terminal, Homebrew
        // refuses while any of them is installed: "Refusing to untap <tap> because it contains the following
        // installed formulae:", then one name per line.
        let untap = command(["untap", name], at: path)
        reporter.phase(String(localized: "Removing \(name)", bundle: #bundle))
        reporter.command(untap.shortDisplayString)
        let result = try await runQuery(untap)
        guard !result.succeeded else { return }
        let lines = (result.stderr + "\n" + result.stdout).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let refusal = lines.firstIndex(where: { $0.contains("Refusing to untap") }) {
            let names = lines[(refusal + 1)...].prefix { !$0.isEmpty && !$0.contains(" ") }.map(TapName.shortName)
            let list = Array(names).sentenceList
            let message = names.isEmpty
                ? String(localized: "Couldn’t remove \(name) because apps or tools from it are still installed. Remove them first.", bundle: #bundle)
                : String(localized: "Couldn’t remove \(name) because apps or tools from it are still installed: \(list). Remove them first.", bundle: #bundle)
            throw BrewError.commandFailed(command: untap.shortDisplayString, exitCode: result.exitCode, message: message)
        }
        throw Self.queryFailure(result, command: untap.shortDisplayString)
    }

    /// `brew trust <tap>` writes the user's own trust list (`~/.homebrew/trust.json`), so it runs without
    /// administrator rights; as root it would write root's list instead.
    public func trustTap(_ name: String, reporter: OperationReporter) async throws {
        guard TapName.isValid(name) else {
            throw BrewError.unsupported(String(localized: "Couldn’t trust “\(name)” because it isn’t a source name.",
                                               bundle: #bundle))
        }
        let path = try requirePath()
        let trust = command(["trust", name], at: path)
        reporter.command(trust.shortDisplayString)
        let result = try await runQuery(trust)
        guard !result.succeeded else { return }
        // A Homebrew from before tap trust has no `trust` command, and loads every tap anyway.
        if (result.stderr + result.stdout).localizedCaseInsensitiveContains("unknown command") { return }
        throw Self.queryFailure(result, command: trust.shortDisplayString)
    }
}
