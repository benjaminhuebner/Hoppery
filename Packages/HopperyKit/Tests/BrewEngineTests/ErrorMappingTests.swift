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

    @Test("An unrecognized failure says what couldn’t be done; the tool's own line stays in the expert text")
    func fallback() {
        let error = brewFailure(["==> Installing Cask firefox", "Error: firefox: something unexpected happened"])
        #expect(error == .commandFailed(command: "brew install --cask firefox", exitCode: 1,
                                        message: "Couldn’t install it. Try again.",
                                        detail: "firefox: something unexpected happened"))
        #expect(error.technicalDescription == "brew install --cask firefox exited with 1: firefox: something unexpected happened")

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

    @Test("Display names strip taps and the cask: prefix")
    func displayNames() {
        #expect(BrewOutputParser.displayName("cameroncooke/axe/axe") == "axe")
        #expect(BrewOutputParser.displayName("cask:1password-cli") == "1password-cli")
        #expect(BrewOutputParser.displayName("firefox") == "firefox")
    }
}
