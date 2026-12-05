//
//  ErrorMappingTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

import BrewCore
@testable import BrewEngine
import Testing

@Suite("Error mapping")
struct ErrorMappingTests {
    private func brewFailure(_ lines: [String], token: String? = "firefox", exitCode: Int32 = 1) -> BrewError {
        var parser = BrewOutputParser(tool: .homebrew, action: .install)
        _ = parser.consume(lines: lines)
        return parser.failure(exitCode: exitCode, command: "brew install --cask firefox", token: token)
    }

    private func zbFailure(_ lines: [String], token: String? = "jq") -> BrewError {
        var parser = BrewOutputParser(tool: .zerobrew, action: .install)
        _ = parser.consume(lines: lines)
        return parser.failure(exitCode: 1, command: "zb install jq", token: token)
    }

    private func message(_ error: BrewError) -> String { error.errorDescription ?? "" }

    @Test("sudo without a usable password prompt")
    func passwordRequired() {
        #expect(brewFailure(["sudo: a password is required"]) == .passwordRequired)
        #expect(brewFailure(["sudo: a terminal is required to read the password; either use the -S option to read from standard input or configure an askpass helper"]) == .passwordRequired)
    }

    @Test("Cancelling the askpass dialog")
    func cancelled() {
        #expect(brewFailure(["sudo: no password was provided", "sudo: a password is required"]) == .userCancelled)
    }

    @Test("Wrong password")
    func wrongPassword() {
        let error = brewFailure(["Sorry, try again.", "sudo: 3 incorrect password attempts"])
        #expect(message(error).contains("password wasn’t accepted"))
    }

    @Test("Homebrew refuses every command until Xcode's license agreement is accepted")
    func xcodeLicense() {
        // What brew.sh prints instead of running the command.
        let error = brewFailure(["Error: You have not agreed to the Xcode license. Please resolve this by running:",
                                 "  sudo xcodebuild -license accept"])
        #expect(error == .blocked(.xcodeLicense))
        #expect(!message(error).contains("sudo"))
    }

    @Test("An app already in /Applications points to Keep Up to Date with Hoppery")
    func appAlreadyExists() {
        let lines = ["==> Installing Cask firefox",
                     "Error: firefox: It seems there is already an App at '/Applications/Firefox.app'."]
        // Next to the app's own name (its row, its page), the line says "it".
        #expect(message(brewFailure(lines)) == "Couldn’t install it because a copy is already in your Applications folder. Choose Keep Up to Date with Hoppery to use your copy.")
        // Without a package the app in the way is named by its file.
        #expect(message(brewFailure(lines, token: nil)).hasPrefix("Couldn’t install Firefox because a copy"))
    }

    @Test("Adopt refused because the installed copy is a different version")
    func adoptVersionMismatch() {
        let error = brewFailure([
            "==> Adopting existing App at '/Applications/Foo.app'",
            "Error: The bundle short version of /opt/homebrew/Caskroom/foo/2.0/Foo.app is 2.0 but is 1.5 for /Applications/Foo.app!",
            "Error: It seems the existing App is different from the one being installed.",
        ], token: "foo")
        let expected = "Couldn’t keep it up to date because your copy is a different version. Move your copy to the Trash, then get it again."
        #expect(message(error) == expected)

        // Without Info.plists Homebrew compares the bundles with diff and prints only the CaskError.
        let diffOnly = brewFailure(["Error: It seems the existing App is different from the one being installed."], token: "foo")
        #expect(message(diffOnly) == expected)
    }

    @Test("Conflicting casks")
    func conflicts() {
        let error = brewFailure(["Error: Cask 'docker-desktop' conflicts with 'docker'."], token: "docker-desktop")
        // The app being installed is "it" (its row says "Docker Desktop"); the other one only has its short name.
        #expect(message(error) == "Couldn’t install it while docker is installed. Remove docker first.")
    }

    @Test("An untrusted tap becomes Hoppery's question, never Homebrew's Terminal fix")
    func untrustedTap() {
        // Homebrew 7's message, as `brew info` prints it.
        let error = brewFailure([
            "Error: Refusing to load cask sikarugir-app/sikarugir/sikarugir from untrusted tap sikarugir-app/sikarugir.",
            "Run `brew trust --cask sikarugir-app/sikarugir/sikarugir` or `brew trust sikarugir-app/sikarugir` to trust it.",
        ], token: "sikarugir-app/sikarugir/sikarugir")
        #expect(message(error) == TapTrust.refusal(tap: "sikarugir-app/sikarugir"))
        #expect(TapTrust.tap(inRefusal: message(error)) == "sikarugir-app/sikarugir")
        #expect(!message(error).contains("brew trust"))
        #expect(!message(error).contains("Terminal"))
    }

    @Test("A cask other casks depend on names them")
    func requiredByOneCask() {
        // As Homebrew's own spec prints it.
        let error = brewFailure([
            "Error: Refusing to uninstall local-transmission-zip",
            "because it is required by with-depends-on-cask, which is currently installed.",
            "You can override this and force removal with:",
            "  brew uninstall --ignore-dependencies local-transmission-zip",
        ], token: "local-transmission-zip")
        #expect(message(error) == "Couldn’t remove it because with-depends-on-cask needs it. Remove with-depends-on-cask first.")
    }

    @Test("A formula other packages depend on names them, by their short names")
    func requiredBySeveralPackages() {
        // For formulae Homebrew names the keg by its path; the dependents are formula and cask names.
        let error = brewFailure([
            "Error: Refusing to uninstall /opt/homebrew/Cellar/softnet/0.26.0",
            "because it is required by openai/tools/tart and orbstack, which are currently installed.",
            "You can override this and force removal with:",
            "  brew uninstall --ignore-dependencies openai/tools/softnet",
        ], token: "openai/tools/softnet")
        #expect(message(error) == "Couldn’t remove it because tart and orbstack need it. Remove them first.")
        #expect(!message(error).contains("ignore-dependencies"))

        let three = brewFailure([
            "Error: Refusing to uninstall openssl@3",
            "because it is required by curl, wget and python@3.13, which are currently installed.",
        ], token: "openssl@3")
        #expect(message(three) == "Couldn’t remove it because curl, wget, and python@3.13 need it. Remove them first.")
    }

    @Test("Wrong processor architecture")
    func architecture() {
        let error = brewFailure(["Error: whisky: This cask depends on hardware architecture being one of [{:type=>:arm, :bits=>64}], but you are running {:type=>:intel, :bits=>64}."], token: "whisky")
        guard case .unsupported(let text) = error else { Issue.record("expected .unsupported, got \(error)"); return }
        #expect(text == "Couldn’t install it because it isn’t available for Intel-based Macs.")
    }

    @Test("Minimum macOS version")
    func minimumMacOS() {
        let error = brewFailure(["Error: Cask 'foo' does not run on macOS versions older than Sequoia."], token: "foo")
        #expect(error == .unsupported("Couldn’t install it because it needs macOS Sequoia or later."))
    }

    @Test("Unknown packages say where the next step is")
    func notFound() {
        let expected = "Couldn’t find it. Its source may no longer offer it."
        #expect(message(brewFailure(["Error: No available formula with the name \"nope\". Did you mean nop?"], token: "nope"))
                == expected)
        #expect(message(brewFailure(["Error: Cask 'nope' is unavailable: No Cask with this name exists."], token: "nope"))
                == expected)
        #expect(message(zbFailure(["error: missing formula 'nope'"], token: "nope")) == expected)
        #expect(BrewError.notFound("the download").errorDescription == "Couldn’t find the download. Try again later.")
    }

    @Test("Network failures")
    func network() {
        let curl = brewFailure(["curl: (6) Could not resolve host: github.com",
                                "Error: firefox: Download failed on Cask 'firefox' with message: Download failed"])
        #expect(curl == .network("Couldn’t download it. Check your internet connection and try again."))
        let zb = zbFailure(["error: network failure: error sending request for url (https://ghcr.io/v2/)"])
        #expect(zb == .network("Couldn’t download it. Check your internet connection and try again."))
    }

    @Test("Caveats and normal output don't hide the actual error")
    func errorLinesDecideFirst() {
        // libpq's keg-only caveat says "because it conflicts with PostgreSQL".
        let error = brewFailure([
            "curl: (6) Could not resolve host: ghcr.io",
            "==> Pouring libpq--17.bottle.tar.gz",
            "==> Caveats",
            "==> libpq",
            "libpq is keg-only, which means it was not symlinked into /opt/homebrew,",
            "because it conflicts with PostgreSQL.",
        ], token: "libpq")
        #expect(error == .network("Couldn’t download it. Check your internet connection and try again."))

        // Without a matching error line, output before the caveats still counts (stderr of a failed command).
        let blocked = brewFailure(["==> Moving App 'Foo.app' to '/Applications/Foo.app'",
                                   "mv: rename Foo.app: Operation not permitted",
                                   "Error: Failure while executing; `/bin/mv` exited with 1."], token: "foo")
        #expect(message(blocked).contains("App Management"))
        let caveatOnly = brewFailure(["==> Caveats", "libpq is keg-only because it conflicts with PostgreSQL.",
                                      "Error: something unexpected happened"], token: "libpq")
        #expect(message(caveatOnly) == "Couldn’t install it. Try again.")
    }

    @Test("Checksum mismatch")
    func checksum() {
        let error = brewFailure(["Error: Cask firefox (160.0) reports different checksum: 1234",
                                 "       SHA-256 checksum of downloaded file: abcd"])
        guard case .verificationFailed = error else { Issue.record("expected .verificationFailed, got \(error)"); return }
        #expect(message(error) == "Couldn’t verify the download. Try again later.")
    }

    @Test("App Management permission")
    func appManagement() {
        let error = brewFailure(["Error: Cannot change the ownership of '/Applications/Firefox.app' because your terminal does not have App Management permissions."])
        #expect(message(error).contains("App Management"))
    }

    @Test("zerobrew specifics")
    func zerobrewSpecifics() {
        #expect(message(zbFailure(["error: Initialization required. Run 'zb init' first."])).contains("isn’t set up yet"))
        let cask = zbFailure(["error: cask 'iterm2' has no binary artifacts (found: uninstall, app, zap); only casks with 'binary' artifacts are currently supported"], token: "cask:iterm2")
        #expect(cask == .unsupported("Couldn’t install it with zerobrew. Use Homebrew for it instead."))
        let tap = zbFailure(["error: tap formula 'user/tap/x' is not supported (only homebrew/core)"], token: "user/tap/x")
        guard case .unsupported = tap else { Issue.record("expected .unsupported, got \(tap)"); return }
    }

    @Test("An unrecognized failure says what couldn’t be done; the tool's own line stays in the expert text")
    func fallback() {
        let error = brewFailure(["==> Installing Cask firefox", "Error: firefox: something unexpected happened"])
        #expect(error == .commandFailed(command: "brew install --cask firefox", exitCode: 1,
                                        message: "Couldn’t install it. Try again.",
                                        detail: "firefox: something unexpected happened"))
        #expect(error.technicalDescription == "brew install --cask firefox exited with code 1: firefox: something unexpected happened")

        // The verb comes from what the parser was doing, or from the command when nobody says.
        var upgrade = BrewOutputParser(tool: .homebrew, action: .upgrade)
        _ = upgrade.consume(lines: ["Error: something odd"])
        #expect(message(upgrade.failure(exitCode: 1, command: "brew reinstall --cask firefox", token: "firefox"))
                == "Couldn’t update it. Try again.")
        var removal = BrewOutputParser(tool: .zerobrew, action: .uninstall)
        _ = removal.consume(lines: ["error: something odd"])
        #expect(message(removal.failure(exitCode: 1, command: "zb uninstall jq", token: "jq")) == "Couldn’t remove it. Try again.")
        func query(_ command: String) -> String {
            message(BrewOutputParser.failure(errorLines: ["something odd"], otherLines: [], tool: .homebrew, exitCode: 1,
                                             command: command, token: nil))
        }
        #expect(query("/opt/homebrew/bin/brew tap acme/apps") == "Couldn’t add the source. Try again.")
        #expect(query("brew untap acme/apps") == "Couldn’t remove the source. Try again.")
        #expect(query("brew trust acme/apps") == "Couldn’t trust the source. Try again.")
        #expect(query("brew install --formula pkgconf") == "Couldn’t install this tool. Try again.")
        #expect(query("brew outdated --json=v2") == "Couldn’t finish because Homebrew stopped. Try again.")
        #expect(query("brew update") == "Couldn’t finish because Homebrew stopped. Try again.")

        let silent = BrewOutputParser.failure(errorLines: [], otherLines: [], tool: .zerobrew, exitCode: 101,
                                              command: "zb update", token: nil)
        #expect(silent == .commandFailed(command: "zb update", exitCode: 101,
                                         message: "Couldn’t finish because zerobrew stopped. Try again."))
        // The exit code stays in the expert text.
        #expect(silent.technicalDescription.contains("101"))
    }

    /// What every Homebrew failure says: "Couldn’t …", no Homebrew words, no paths or commands. Homebrew's own lines
    /// stay in the output and the console.
    @Test("Failure lines start with Couldn’t and use plain words")
    func plainWords() {
        let failures: [[String]] = [
            ["sudo: 3 incorrect password attempts"],
            ["Error: Another active Homebrew process is already running."],
            ["Error: firefox: It seems there is already an App at '/Applications/Firefox.app'."],
            ["Error: It seems the existing App is different from the one being installed."],
            ["Error: Refusing to load cask a/b/c from untrusted tap a/b."],
            ["Error: Refusing to uninstall /opt/homebrew/Cellar/softnet/0.26.0",
             "because it is required by openai/tools/tart and orbstack, which are currently installed."],
            ["Error: whisky: This cask depends on hardware architecture being one of [{:type=>:arm, :bits=>64}], but you are running {:type=>:intel, :bits=>64}."],
            ["Error: Cask 'foo' does not run on macOS versions older than Sequoia."],
            ["Error: This cask requires macOS 27."],
            ["Error: Cask 'docker-desktop' conflicts with 'docker'."],
            ["Error: foo conflicts with something odd"],
            ["mv: rename Foo.app: Operation not permitted"],
            ["Error: Cask firefox (160.0) reports different checksum: 1234"],
            ["Error: No such keg: /opt/homebrew/Cellar/jq"],
            ["curl: (6) Could not resolve host: github.com"],
            ["Error: Permission denied @ rb_sysopen - /opt/homebrew/var/x"],
            ["Error: No available cask with the name \"nope\"."],
            // Not recognized: Homebrew's own words, paths and commands must not come through.
            ["Error: Cask 'firefox' definition is invalid: undefined method 'livecheck' for an instance of Cask::DSL"],
            ["Error: No such file or directory @ rb_sysopen - /opt/homebrew/Caskroom/firefox/.metadata/config.json"],
            ["Error: Failure while executing; `/usr/bin/env /opt/homebrew/Library/Homebrew/shims/shared/curl --disable` exited with 1."],
            ["==> Pouring jq--1.8.1.arm64_tahoe.bottle.tar.gz", "Formula jq is keg-only"],
        ]
        let words = #/(?i)\b(casks?|formula|formulae|packages?|taps?|kegs?|bottles?|catalog|analytics|sudo|administrator|checksums?|exit code)\b/#
        for lines in failures {
            let text = message(brewFailure(lines, token: "firefox"))
            #expect(text.hasPrefix("Couldn’t") || text.hasPrefix("Your password"), "\(text)")
            #expect(text.firstMatch(of: words) == nil, "\(text)")
            #expect(!text.contains("/opt/homebrew") && text.firstMatch(of: #/\bbrew\b/#) == nil, "\(text)")
            #expect(!text.contains("`") && !text.contains("::"), "\(text)")
            // The app's row already names it: never Homebrew's short name for it.
            #expect(!text.localizedCaseInsensitiveContains("firefox"), "\(text)")
        }
    }

    @Test("Display names strip taps and the cask: prefix")
    func displayNames() {
        #expect(BrewOutputParser.displayName("cameroncooke/axe/axe") == "axe")
        #expect(BrewOutputParser.displayName("cask:1password-cli") == "1password-cli")
        #expect(BrewOutputParser.displayName("firefox") == "firefox")
    }
}
