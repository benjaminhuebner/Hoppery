//
//  TapTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 15.11.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

/// Captured read-only from Homebrew 7.0.14 with third-party taps, trimmed: `brew tap-info --json --installed`
/// (homebrew/core and homebrew/cask keep two names each), `brew trust --json=v1`, `brew info --json=v2 --formula
/// openai/tools/softnet openai/tools/tart`, and the refusal `brew info --json=v2 --cask openai/tools/openai` printed
/// for an untrusted tap.
enum TapFixtures {
    static let tapInfoJSON = #"""
    [{"name":"cameroncooke/axe","user":"cameroncooke","repo":"axe","repository":"axe","path":"/opt/homebrew/Library/Taps/cameroncooke/homebrew-axe","installed":true,"official":false,"trusted":false,"formula_names":["cameroncooke/axe/axe"],"cask_tokens":[],"remote":"https://github.com/cameroncooke/homebrew-axe","custom_remote":false,"private":false},{"name":"homebrew/cask","user":"Homebrew","repo":"cask","repository":"cask","path":"/opt/homebrew/Library/Taps/homebrew/homebrew-cask","installed":false,"official":true,"trusted":true,"formula_names":[],"cask_tokens":["0-ad","010-editor"]},{"name":"homebrew/core","user":"Homebrew","repo":"core","repository":"core","path":"/opt/homebrew/Library/Taps/homebrew/homebrew-core","installed":false,"official":true,"trusted":true,"formula_names":["a2ps","a52dec"],"cask_tokens":[]},{"name":"openai/tools","user":"openai","repo":"tools","repository":"tools","path":"/opt/homebrew/Library/Taps/openai/homebrew-tools","installed":true,"official":false,"trusted":false,"formula_names":["openai/tools/orchard","openai/tools/softnet","openai/tools/tart-guest-agent","openai/tools/tart","openai/tools/tunnel-client"],"cask_tokens":["openai/tools/openai"],"remote":"https://github.com/openai/homebrew-tools","custom_remote":false,"private":false},{"name":"sikarugir-app/sikarugir","user":"sikarugir-app","repo":"sikarugir","repository":"sikarugir","path":"/opt/homebrew/Library/Taps/sikarugir-app/homebrew-sikarugir","installed":true,"official":false,"trusted":false,"formula_names":[],"cask_tokens":["sikarugir-app/sikarugir/sikarugir"],"remote":"https://github.com/Sikarugir-App/homebrew-sikarugir","custom_remote":false,"private":false}]
    """#

    static let trustJSON = """
    {
      "taps": [],
      "formulae": [
        "anomalyco/tap/opencode-v2",
        "cameroncooke/axe/axe",
        "cirruslabs/cli/tart",
        "openai/tools/softnet",
        "openai/tools/tart"
      ],
      "casks": [],
      "commands": []
    }
    """

    static let tartInfoJSON = #"""
    {"formulae":[{"name":"tart","full_name":"openai/tools/tart","tap":"openai/tools","oldnames":[],"aliases":[],"desc":"Run macOS and Linux VMs on Apple Hardware","license":"FSL-1.1-ALv2","homepage":"https://github.com/openai/tart","versions":{"stable":"2.42.0","head":null,"bottle":false},"urls":{"stable":{"url":"https://github.com/openai/tart/releases/download/2.42.0/tart.tar.gz"}},"dependencies":["openai/tools/softnet"],"requirements":[{"name":"macos","cask":null,"download":null,"version":null,"contexts":[],"specs":["stable"]},{"name":"macos","cask":null,"download":null,"version":"13","contexts":[],"specs":["stable"]}],"caveats":"See https://tart.run/faq/ for more details.\n","deprecated":false,"disabled":false},{"name":"softnet","full_name":"openai/tools/softnet","tap":"openai/tools","oldnames":[],"aliases":[],"desc":"Software networking with isolation for Tart","license":null,"homepage":"https://github.com/openai/softnet","versions":{"stable":"0.26.0","head":null,"bottle":false},"urls":{"stable":{"url":"https://github.com/openai/softnet/releases/download/0.26.0/softnet.tar.gz"}},"dependencies":[],"requirements":[{"name":"macos","cask":null,"download":null,"version":"26","contexts":[],"specs":["stable"]}],"caveats":"See the Github repository for more information\n","deprecated":false,"disabled":false}],"casks":[]}
    """#

    static let untrustedCaskStderr = """
    Error: Refusing to load cask openai/tools/openai from untrusted tap openai/tools.
    Run `brew trust --cask openai/tools/openai` or `brew trust openai/tools` to trust it.

    """
}

@Suite("Third-party taps")
struct TapTests {
    let fakeTool = "/usr/bin/true"

    // MARK: Reading the taps

    @Test("Taps, their packages and what Homebrew trusts are read from tap-info and the trust list")
    func tapCatalog() async throws {
        let fake = FakeExecutor([
            "tap-info --json --installed": .init(output: TapFixtures.tapInfoJSON),
            "trust --json=v1": .init(output: TapFixtures.trustJSON),
            "info --json=v2 --formula openai/tools/softnet openai/tools/tart": .init(output: TapFixtures.tartInfoJSON),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let catalog = try await brew.tapCatalog(previous: .empty)

        // homebrew/core and homebrew/cask come from the JSON API, not from here.
        #expect(catalog.taps.map(\.name) == ["cameroncooke/axe", "openai/tools", "sikarugir-app/sikarugir"])
        let tools = try #require(catalog.tap(named: "openai/tools"))
        #expect(!tools.isTrusted)
        #expect(tools.caskTokens == ["openai/tools/openai"])
        #expect(tools.trustedPackages == ["openai/tools/softnet", "openai/tools/tart"])
        #expect(tools.webURL?.absoluteString == "https://github.com/openai/homebrew-tools")

        // Details only for what Homebrew trusts: the two formulae trusted one by one. The untrusted `openai` cask and
        // the untrusted sikarugir tap aren't asked about, and nothing turns Homebrew's trust check off.
        #expect(catalog.details[TapCatalog.detailsKey(tap: "openai/tools", kind: .formula)] != nil)
        #expect(catalog.details[TapCatalog.detailsKey(tap: "openai/tools", kind: .cask)] == nil)
        #expect(!fake.argumentLines.contains { $0.contains("openai/tools/openai") || $0.contains("sikarugir") })
        #expect(fake.commands.allSatisfy { $0.environment["HOMEBREW_NO_REQUIRE_TAP_TRUST"] == nil })
        #expect(catalog.refreshedAt != nil)
    }

    @Test("A details query that fails keeps the details read before")
    func failedDetailsKeepPrevious() async throws {
        let fake = FakeExecutor([
            "tap-info --json --installed": .init(output: TapFixtures.tapInfoJSON),
            "trust --json=v1": .init(output: TapFixtures.trustJSON),
            "info --json=v2 --formula cameroncooke/axe/axe": .init(exitCode: 1, stderr: "Error: Something broke.\n"),
        ])
        let key = TapCatalog.detailsKey(tap: "cameroncooke/axe", kind: .formula)
        let previous = TapCatalog(details: [key: Data("{\"formulae\":[],\"casks\":[]}".utf8)])
        let catalog = try await HomebrewBackend(executablePath: fakeTool, executor: fake).tapCatalog(previous: previous)
        #expect(catalog.details[key] == previous.details[key])
    }

    @Test("A Homebrew without tap trust trusts every tap")
    func homebrewBeforeTrust() async throws {
        let info = #"[{"name":"foo/bar","installed":true,"official":false,"formula_names":["foo/bar/baz"],"cask_tokens":[]}]"#
        let fake = FakeExecutor([
            "tap-info --json --installed": .init(output: info),
            "trust --json=v1": .init(exitCode: 1, stderr: "Error: Unknown command: trust\n"),
            "info --json=v2 --formula foo/bar/baz": .init(output: #"{"formulae":[],"casks":[]}"#),
        ])
        let catalog = try await HomebrewBackend(executablePath: fakeTool, executor: fake).tapCatalog(previous: .empty)
        #expect(catalog.tap(named: "foo/bar")?.isTrusted == true)
        #expect(fake.argumentLines.contains("info --json=v2 --formula foo/bar/baz"))
    }

    @Test("Taps that can't be listed throw, so the caller keeps what it has")
    func tapInfoFailure() async {
        let fake = FakeExecutor(["tap-info --json --installed": .init(exitCode: 1, stderr: "Error: No such file or directory\n")])
        await #expect(throws: BrewError.self) {
            _ = try await HomebrewBackend(executablePath: fakeTool, executor: fake).tapCatalog(previous: .empty)
        }
    }

    // MARK: Installing from a tap

    @Test("Get on an app of an untrusted tap stops before Homebrew installs and trusts it on its own")
    func untrustedInstallAsksFirst() async throws {
        let fake = FakeExecutor([
            "info --json=v2 --cask openai/tools/openai": .init(exitCode: 1, stderr: TapFixtures.untrustedCaskStderr),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        let error = await #expect(throws: BrewError.self) {
            try await brew.install(token: "openai/tools/openai", kind: .cask, reporter: .discard)
        }
        #expect(error?.errorDescription == TapTrust.refusal(tap: "openai/tools"))
        #expect(fake.argumentLines == ["info --json=v2 --cask openai/tools/openai"], "no `brew install` ran")
        #expect(await brew.untrustedTap(of: "openai/tools/openai", kind: .cask) == "openai/tools")
    }

    @Test("A trusted tap's app installs by its full token")
    func trustedInstallUsesFullToken() async throws {
        let fake = FakeExecutor([
            "info --json=v2 --cask openai/tools/openai": .init(output: #"{"formulae":[],"casks":[]}"#),
            "install --cask openai/tools/openai": .init(output: "🍺  openai was successfully installed!\r\n"),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        try await brew.install(token: "openai/tools/openai", kind: .cask, reporter: .discard)
        #expect(fake.argumentLines == ["info --json=v2 --cask openai/tools/openai", "install --cask openai/tools/openai"])
        #expect(brew.commandPreview(.install, token: "openai/tools/openai", kind: .cask)
            == "brew install --cask openai/tools/openai")
        #expect(brew.commandPreview(.uninstallRemovingData, token: "openai/tools/openai", kind: .cask)
            == "brew uninstall --cask --zap openai/tools/openai")
    }

    @Test("A slash is accepted only in a tap package's full name")
    func tokensWithSlashes() async throws {
        for valid in ["openai/tools/tart", "openssl@3", "cask:op", "foo_bar/homebrew.tap/name+x@2"] {
            #expect((try? PackageToken.validated(valid)) == valid)
        }
        for invalid in ["openai/tart", "a/b/c/d", "../tools/tart", "openai/../tart", "-x/y/z", "a//b", "/usr/bin/x",
                        "openai/tools/", "openai/tools/-rf"] {
            #expect((try? PackageToken.validated(invalid)) == nil, "\(invalid)")
        }
        let fake = FakeExecutor([:])
        await #expect(throws: BrewError.self) {
            try await HomebrewBackend(executablePath: fakeTool, executor: fake)
                .install(token: "openai/tart", kind: .formula, reporter: .discard)
        }
        #expect(fake.commands.isEmpty)
    }

    // MARK: Adding, removing, trusting

    @Test("Adding a tap runs brew tap with its name and the git address given")
    func addTap() async throws {
        let fake = FakeExecutor([
            "tap openai/tools": .init(),
            "tap foo/bar https://git.example.com/foo/homebrew-bar.git": .init(),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        try await brew.addTap(TapReference(name: "openai/tools"), reporter: .discard)
        try await brew.addTap(try #require(TapReference.parse("https://git.example.com/foo/homebrew-bar.git")),
                              reporter: .discard)
        #expect(fake.argumentLines == ["tap openai/tools", "tap foo/bar https://git.example.com/foo/homebrew-bar.git"])
        #expect(fake.commands.allSatisfy { !$0.usePTY })

        await #expect(throws: BrewError.self) {
            try await brew.addTap(TapReference(name: "homebrew/core"), reporter: .discard)
        }
    }

    @Test("A tap that doesn't exist says so, without git's output")
    func addMissingTap() async {
        let fake = FakeExecutor([
            "tap nobody/nothing": .init(exitCode: 1, stderr: """
                ==> Tapping nobody/nothing
                Cloning into '/opt/homebrew/Library/Taps/nobody/homebrew-nothing'...
                remote: Repository not found.
                fatal: repository 'https://github.com/nobody/homebrew-nothing/' not found
                Error: Failure while executing; `git clone https://github.com/nobody/homebrew-nothing /opt/homebrew/Library/Taps/nobody/homebrew-nothing --origin=origin --template= --config core.fsmonitor=false` exited with 128.

                """),
        ])
        let error = await #expect(throws: BrewError.self) {
            try await HomebrewBackend(executablePath: fakeTool, executor: fake)
                .addTap(TapReference(name: "nobody/nothing"), reporter: .discard)
        }
        #expect(error?.errorDescription == "Couldn’t find a source at https://github.com/nobody/homebrew-nothing. Check the name, and that the source is public.")
    }

    @Test("Removing a tap never forces, and Homebrew's refusal names what is installed")
    func removeTap() async throws {
        let fake = FakeExecutor([
            "untap foo/bar": .init(),
            "untap openai/tools": .init(exitCode: 1, stderr: """
                Error: Refusing to untap openai/tools because it contains the following installed formulae:
                openai/tools/softnet
                openai/tools/tart

                """),
        ])
        let brew = HomebrewBackend(executablePath: fakeTool, executor: fake)
        try await brew.removeTap("foo/bar", reporter: .discard)
        let error = await #expect(throws: BrewError.self) {
            try await brew.removeTap("openai/tools", reporter: .discard)
        }
        #expect(error?.errorDescription == "Couldn’t remove openai/tools because apps or tools from it are still installed: softnet and tart. Remove them first.")
        #expect(!fake.argumentLines.contains { $0.contains("--force") || $0.contains("-f") })
        #expect(fake.commands.allSatisfy { !$0.usePTY }, "without a terminal Homebrew can't be talked into it")
    }

    @Test("Trusting a tap runs brew trust as the user, and is a no-op before tap trust existed")
    func trustTap() async throws {
        let fake = FakeExecutor(["trust openai/tools": .init(output: "Trusted tap: openai/tools\n")])
        try await HomebrewBackend(executablePath: fakeTool, executor: fake).trustTap("openai/tools", reporter: .discard)
        #expect(fake.argumentLines == ["trust openai/tools"])
        #expect(fake.commands.first?.executable == fakeTool, "no sudo, no administrator rights")

        let old = FakeExecutor(["trust foo/bar": .init(exitCode: 1, stderr: "Error: Unknown command: trust\n")])
        try await HomebrewBackend(executablePath: fakeTool, executor: old).trustTap("foo/bar", reporter: .discard)

        await #expect(throws: BrewError.self) {
            try await HomebrewBackend(executablePath: fakeTool, executor: FakeExecutor([:]))
                .trustTap("not a tap", reporter: .discard)
        }
    }

    // MARK: Installed packages

    @Test("Installed tap packages keep their full names, so they match their tap's entries")
    func installedTapPackages() throws {
        let response = try HomebrewInfoResponse.decode(#"""
        {"formulae":[{"name":"tart","full_name":"openai/tools/tart","tap":"openai/tools","installed":[{"version":"2.42.0","installed_on_request":true,"time":1763000000}],"linked_keg":"2.42.0","aliases":[],"oldnames":[]},
                     {"name":"tart","full_name":"tart","tap":"homebrew/core","installed":[{"version":"1.0","installed_on_request":true}],"linked_keg":"1.0","aliases":[],"oldnames":[]}],
         "casks":[{"token":"sikarugir","full_token":"sikarugir-app/sikarugir/sikarugir","tap":"sikarugir-app/sikarugir","installed":"1.0","artifacts":[],"old_tokens":[]}]}
        """#)
        let formulae = response.formulae.compactMap(HomebrewMapping.installedPackage)
        #expect(formulae.map(\.appID) == [.formula("openai/tools/tart"), .formula("tart")])
        #expect(formulae.first?.token == "openai/tools/tart")
        let cask = HomebrewMapping.installedPackage(response.casks[0], home: URL(fileURLWithPath: "/tmp"), readApp: { _ in nil })
        #expect(cask.appID == .cask("sikarugir-app/sikarugir/sikarugir"))
        #expect(cask.appID.tap == "sikarugir-app/sikarugir")
    }
}
