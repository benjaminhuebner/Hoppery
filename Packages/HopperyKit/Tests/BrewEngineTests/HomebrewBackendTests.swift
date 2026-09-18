//
//  HomebrewBackendTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 18.09.26.
//

import BrewCore
@testable import BrewEngine
import Foundation
import Testing

@Suite("Homebrew backend")
struct HomebrewBackendTests {
    @Test("Version and commands")
    func versionAndCommands() {
        #expect(HomebrewBackend.parseVersion("Homebrew 7.0.13-138-g097e0b5\n") == "7.0.13")
        #expect(HomebrewBackend.parseVersion("Homebrew 4.4.31\nHomebrew/homebrew-core (git revision 1a2b)") == "4.4.31")
        #expect(HomebrewBackend.parseVersion("command not found") == nil)

        let brew = HomebrewBackend(executablePath: "/usr/bin/true", executor: FakeExecutor([:]))
        #expect(brew.commandPreview(.install, token: "firefox", kind: .cask) == "brew install --cask firefox")
        #expect(brew.commandPreview(.install, token: "jq", kind: .formula) == "brew install --formula jq")
        #expect(brew.commandPreview(.upgrade, token: "firefox", kind: .cask) == "brew upgrade --cask firefox")
        #expect(brew.commandPreview(.uninstall, token: "firefox", kind: .cask) == "brew uninstall --cask firefox")
        #expect(brew.commandPreview(.uninstallRemovingData, token: "firefox", kind: .cask) == "brew uninstall --cask --zap firefox")
        #expect(brew.commandPreview(.uninstallRemovingData, token: "jq", kind: .formula) == "brew uninstall --formula jq")
        #expect(brew.commandPreview(.adopt, token: "firefox", kind: .cask) == "brew install --cask --adopt firefox")
        #expect(brew.commandPreview(.adopt, token: "jq", kind: .formula) == "")
    }

    @Test("Installing a cask that is still in the Caskroom reinstalls it")
    func reinstallsCaskStillInCaskroom() async throws {
        // A Homebrew prefix of its own: bin/brew (any executable) and the Caskroom folder of an app that was moved to
        // the Trash by hand. `brew install --cask` would only say it's installed; `reinstall` puts the app back.
        let prefix = try TemporaryDirectory()
        let bin = prefix.url.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: bin.appending(path: "brew").path,
                                                   withDestinationPath: "/usr/bin/true")
        try FileManager.default.createDirectory(at: prefix.url.appending(path: "Caskroom/firefox/146.0"),
                                                withIntermediateDirectories: true)

        let fake = FakeExecutor([
            "reinstall --cask firefox": .init(output: "==> Reinstalling Cask firefox\r\n🍺  firefox was successfully reinstalled!\r\n"),
        ])
        let brew = HomebrewBackend(executablePath: bin.appending(path: "brew").path, executor: fake)
        try await brew.install(token: "firefox", kind: .cask, reporter: .discard)
        #expect(fake.argumentLines == ["reinstall --cask firefox"])
        #expect(fake.commands.first?.usePTY == true)
        // Expert mode shows the command that really runs; the plain install command stays the generic one.
        #expect(brew.installCommandPreview(token: "firefox", kind: .cask) == "brew reinstall --cask firefox")
        #expect(brew.installCommandPreview(token: "rectangle", kind: .cask) == "brew install --cask rectangle")
        #expect(brew.commandPreview(.install, token: "firefox", kind: .cask) == "brew install --cask firefox")

        // Not in the Caskroom: a new install. A formula never takes this path.
        let path = bin.appending(path: "brew").path
        #expect(HomebrewBackend.installArguments(["install", "--cask", "rectangle"], action: .install, token: "rectangle",
                                                 kind: .cask, brewPath: path) == ["install", "--cask", "rectangle"])
        #expect(HomebrewBackend.installArguments(["install", "--formula", "firefox"], action: .install, token: "firefox",
                                                 kind: .formula, brewPath: path) == ["install", "--formula", "firefox"])
        // A tap's cask lives in the Caskroom under its short name.
        #expect(HomebrewBackend.installArguments(["install", "--cask", "acme/apps/firefox"], action: .install,
                                                 token: "acme/apps/firefox", kind: .cask, brewPath: path)
                == ["reinstall", "--cask", "acme/apps/firefox"])
        // Adopting is never a reinstall.
        #expect(HomebrewBackend.installArguments(["install", "--cask", "--adopt", "firefox"], action: .adopt,
                                                 token: "firefox", kind: .cask, brewPath: path)
                == ["install", "--cask", "--adopt", "firefox"])
    }

    @Test("Environment disables prompts, auto-update and autoremove, keeps Homebrew's cleanup")
    func environment() {
        // An explicit askpass keeps the test from writing the real helper into Application Support.
        let askpass = URL(fileURLWithPath: "/nonexistent/Hoppery/askpass")
        let env = HomebrewBackend.environment(askpass: askpass)
        #expect(env["HOMEBREW_NO_ASK"] == "1")
        #expect(env["HOMEBREW_NO_AUTO_UPDATE"] == "1")
        #expect(env["HOMEBREW_FORCE_API_AUTO_UPDATE"] == "1")
        #expect(env["HOMEBREW_NO_ENV_HINTS"] == "1")
        #expect(env["HOMEBREW_NO_AUTOREMOVE"] == "1")
        #expect(env["HOMEBREW_NO_INSTALL_CLEANUP"] == nil)
        #expect(env["SUDO_ASKPASS"] == askpass.path)
        #expect(env["PATH"]?.contains("/opt/homebrew/bin") == true)
        #expect(HomebrewBackend.environment(askpass: nil)["SUDO_ASKPASS"] == nil)

        // Backends built for tests don't install the helper either.
        let brew = HomebrewBackend(executablePath: "/usr/bin/true", executor: FakeExecutor([:]))
        #expect(brew.command(["--version"], at: "/usr/bin/true").environment["SUDO_ASKPASS"] == nil)
    }
}
