//
//  TapModelTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Synchronization
import Testing
@MainActor
@Suite struct TapModelTests {
    private let openai = AppID.cask("openai/tools/openai")
    private let tart = AppID.formula("openai/tools/tart")
    private let sikarugir = AppID.cask("sikarugir-app/sikarugir/sikarugir")

    private func model(_ backend: TapBackend) -> HopperyModel {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: backend, .zerobrew: ScriptedBackend(kind: .zerobrew)])
        var snapshot = model.snapshot
        snapshot.apps[openai] = tapApp(openai, name: "OpenAI")
        snapshot.apps[tart] = tapApp(tart, name: "tart")
        // Listed by name only: its tap isn't trusted, so Homebrew doesn't describe it.
        snapshot.apps[sikarugir] = tapApp(sikarugir, name: "sikarugir", version: nil)
        model.snapshot = snapshot
        return model
    }

    // MARK: The question about an untrusted tap

    @Test func getOnAnUntrustedTapAsksThenInstalls() async throws {
        let backend = TapBackend()
        let model = model(backend)

        let first = try #require(model.install(openai))
        await model.wait(for: [first])
        #expect(first.failureMessage == TapTrust.refusal(tap: "openai/tools"))
        #expect(model.trustRequest == TapTrustRequest(tap: "openai/tools", appID: openai, appName: "OpenAI"))
        #expect(backend.calls.isEmpty, "nothing installed before the user answered")

        #expect(await model.trustRequestedTap() == nil)
        #expect(model.trustRequest == nil)
        #expect(backend.calls.first == "trust openai/tools")
        let again = try #require(model.activeOperation(for: openai), "what the user started runs again")
        await model.wait(for: [again])
        #expect(again.state == .succeeded)
        #expect(backend.calls.contains("install openai/tools/openai"))
    }

    /// With the tap list read, Get asks first: no operation fails behind the question.
    @Test func getAsksBeforeStartingWhenTheTapListSaysUntrusted() async throws {
        let backend = TapBackend()
        let model = model(backend)
        model.tapCatalog = TapCatalog(taps: [HomebrewTap(name: "openai/tools", isTrusted: false,
                                                         caskTokens: ["openai/tools/openai"])])

        #expect(model.install(openai) == nil, "nothing starts before the user answered")
        #expect(model.activeOperation(for: openai) == nil)
        #expect(model.operations.isEmpty)
        #expect(model.trustRequest == TapTrustRequest(tap: "openai/tools", appID: openai, appName: "OpenAI"))

        #expect(await model.trustRequestedTap() == nil)
        #expect(model.tapCatalog.taps.first?.isTrusted == true)
        let started = try #require(model.activeOperation(for: openai), "Get runs once the tap is trusted")
        await model.wait(for: [started])
        #expect(started.state == .succeeded)
        #expect(model.trustRequest == nil, "it isn't asked a second time")

        // A package trusted one by one doesn't ask either.
        let other = HopperyModel.previewReplacing(backends: [.homebrew: TapBackend()])
        other.snapshot = model.snapshot
        other.tapCatalog = TapCatalog(taps: [HomebrewTap(name: "openai/tools", isTrusted: false,
                                                         trustedPackages: ["openai/tools/openai"])])
        #expect(other.install(openai) != nil)
        #expect(other.trustRequest == nil)
    }

    @Test func cancellingTheQuestionStartsNothing() {
        let model = model(TapBackend())
        model.tapCatalog = TapCatalog(taps: [HomebrewTap(name: "openai/tools", isTrusted: false)])
        #expect(model.install(openai) == nil)
        model.dismissTrustRequest()
        #expect(model.trustRequest == nil)
        #expect(model.operations.isEmpty, "no failure is left behind")
    }

    @Test func automaticPassesNeverAsk() async throws {
        let backend = TapBackend()
        let model = model(backend)
        model.installed[tart] = InstalledPackage(appID: tart, sourceID: .homebrew, token: tart.token, kind: .formula,
                                                 installedVersion: "1.0")
        model.updates[tart] = PendingUpdate(appID: tart, sourceID: .homebrew, token: tart.token, kind: .formula,
                                            installedVersion: "1.0", availableVersion: "2.0")
        // An automatic pass is running.
        model.maintenanceTask = Task {}
        let op = try #require(model.update(tart))
        await model.wait(for: [op])
        #expect(op.failureMessage == TapTrust.refusal(tap: "openai/tools"))
        #expect(model.trustRequest == nil)
    }

    @Test func taplessInstalledPackagesGetTheirShortName() {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: TapBackend()])
        let id = AppID.formula("cameroncooke/axe/axe")
        model.installed[id] = InstalledPackage(appID: id, sourceID: .homebrew, token: id.token, kind: .formula,
                                               installedVersion: "1.6.0")
        #expect(model.app(id)?.name == "axe")
        #expect(model.app(id)?.offers.first?.sourceName == "Homebrew (cameroncooke/axe)")
    }

    // MARK: Adding and removing taps

    @Test func addingATapTapsAndTrustsItInOneGo() async throws {
        let backend = TapBackend()
        let model = model(backend)
        try await model.addTap(TapReference(name: "foo/bar"))
        #expect(backend.calls == ["tap foo/bar", "trust foo/bar"])
        #expect(model.tapCatalog.tap(named: "foo/bar")?.isTrusted == true)

        // Tapped in Terminal before, not trusted: only the trust is missing.
        let tapped = TapBackend(taps: [HomebrewTap(name: "baz/qux", isTrusted: false)])
        let other = self.model(tapped)
        await other.refreshTaps()
        try await other.addTap(TapReference(name: "baz/qux"))
        #expect(tapped.calls == ["trust baz/qux"])

        await #expect(throws: BrewError.self) { try await model.addTap(TapReference(name: "homebrew/core")) }
    }

    // MARK: Hoppery's own source

    private let ownSource = TapReference.hoppery.name

    @Test func theOwnSourceWaitsForTheOnboardingAndForHomebrew() async {
        let backend = TapBackend()
        let model = model(backend)
        model.preferences.hasCompletedOnboarding = false
        model.addHopperyTapIfNeeded()
        #expect(model.hopperyTapTask == nil, "nothing runs on its own before the onboarding is through")

        // Homebrew isn't there yet (a new Mac): nothing to add it to.
        model.preferences.hasCompletedOnboarding = true
        model.managerStatus[.homebrew] = .notInstalled
        model.addHopperyTapIfNeeded()
        #expect(model.hopperyTapTask == nil)
        model.preferences.hasCompletedOnboarding = false

        // The first run installed Homebrew and ends.
        model.managerStatus[.homebrew] = BackendStatus(isInstalled: true, supportedKinds: [.cask, .formula])
        model.completeOnboarding()
        await model.hopperyTapTask?.value
        #expect(backend.calls == ["tap \(ownSource)", "trust \(ownSource)"])
        #expect(model.preferences.hasAddedHopperyTap)
    }

    @Test func aRefusedAttemptIsMadeAgainAtTheNextLaunchOnly() async {
        // Offline, or safe mode: `brew tap` doesn't work.
        let backend = TapBackend(refusal: .network("offline"))
        let model = model(backend)
        model.addHopperyTapIfNeeded()
        await model.hopperyTapTask?.value
        #expect(backend.calls.isEmpty && model.taps.isEmpty)
        #expect(!model.preferences.hasAddedHopperyTap)
        #expect(model.bannerMessage == nil, "nobody asked for it, so nobody is told")
        let attempts = backend.catalogReads
        model.addHopperyTapIfNeeded()
        await model.hopperyTapTask?.value
        #expect(backend.catalogReads == attempts, "one attempt per launch")
    }

    @Test func anOwnSourceThatIsAlreadyThereIsOnlyTrustedOrLeftAlone() async {
        // Added in Terminal before, not trusted.
        let tapped = TapBackend(taps: [HomebrewTap(name: ownSource, isTrusted: false)])
        let model = model(tapped)
        model.addHopperyTapIfNeeded()
        await model.hopperyTapTask?.value
        #expect(tapped.calls == ["trust \(ownSource)"])
        #expect(model.preferences.hasAddedHopperyTap)

        let trusted = TapBackend(trusted: [ownSource], taps: [HomebrewTap(name: ownSource, isTrusted: true)])
        let other = self.model(trusted)
        other.addHopperyTapIfNeeded()
        await other.hopperyTapTask?.value
        #expect(trusted.calls.isEmpty)
        #expect(other.preferences.hasAddedHopperyTap)
    }

    @Test func theOwnSourcesNoteIsKeptAndSurvivesAReset() {
        let defaults = VolatileDefaults()
        let preferences = Preferences(defaults: defaults)
        #expect(!preferences.hasAddedHopperyTap)
        preferences.hasAddedHopperyTap = true
        preferences.resetToDefaults()
        #expect(Preferences(defaults: defaults).hasAddedHopperyTap, "a reset doesn't bring a removed source back")
    }

    // MARK: A tap app's icon

    @Test func aMacAppFromATapNamesItsOwnPagesForItsIcon() {
        let model = model(TapBackend())
        let id = AppID.cask("acme/apps/lumen")
        var lumen = tapApp(id, name: "Lumen")
        lumen.homepage = URL(string: "https://lumen.example.com/")
        lumen.repository = URL(string: "https://github.com/acme/lumen")
        #expect(model.artworkRequest(for: lumen).iconPages.map(\.host) == ["github.com", "lumen.example.com"])
        // A command line tool has its own placeholder; Homebrew's own apps have their icons in the catalog.
        var tool = tapApp(tart, name: "tart")
        tool.homepage = URL(string: "https://github.com/openai/tart")
        #expect(model.artworkRequest(for: tool).iconPages.isEmpty)
        var firefox = CatalogApp(id: .cask("firefox"), kind: .cask, name: "Firefox")
        firefox.homepage = URL(string: "https://www.mozilla.org/firefox/")
        #expect(model.artworkRequest(for: firefox).iconPages.isEmpty)
    }
}
