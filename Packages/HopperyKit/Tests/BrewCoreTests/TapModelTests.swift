//
//  TapModelTests.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 14.11.26.
//

import Foundation
import Synchronization
import Testing
@testable import BrewCore

/// Homebrew with third-party taps, as Hoppery sees it: installing from a tap nobody trusted fails the way
/// `HomebrewBackend.requireTrust` fails (with `TapTrust.refusal`) until `trustTap` ran; everything else is recorded.
final class TapBackend: PackageBackend {
    private struct State {
        var trusted: Set<String> = []
        var calls: [String] = []
        var taps: [HomebrewTap] = []
        var catalogReads = 0
    }
    private let state: Mutex<State>
    private let base = PreviewBackend(kind: .homebrew, pace: 0)
    /// Thrown by `addTap` and `removeTap`, like safe mode's refusal.
    let refusal: BrewError?
    let catalogFailure: BrewError?

    init(trusted: Set<String> = [], taps: [HomebrewTap] = [], refusal: BrewError? = nil, catalogFailure: BrewError? = nil) {
        state = Mutex(State(trusted: trusted, taps: taps))
        self.refusal = refusal
        self.catalogFailure = catalogFailure
    }

    var calls: [String] { state.withLock { $0.calls } }
    var catalogReads: Int { state.withLock { $0.catalogReads } }
    private func record(_ call: String) { state.withLock { $0.calls.append(call) } }

    var kind: SourceKind { .homebrew }
    func detect() async -> BackendStatus { await base.detect() }
    func installedPackages() async throws -> [InstalledPackage] { try await base.installedPackages() }
    func outdatedPackages(includeSelfUpdating: Bool) async throws -> [PendingUpdate] { [] }
    func install(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        if let tap = await untrustedTap(of: token, kind: kind) {
            throw BrewError.commandFailed(command: "brew info --json=v2 \(token)", exitCode: 1,
                                          message: TapTrust.refusal(tap: tap))
        }
        record("install \(token)")
    }
    func upgrade(token: String, kind: PackageKind, reporter: OperationReporter) async throws {
        if let tap = await untrustedTap(of: token, kind: kind) {
            throw BrewError.commandFailed(command: "brew upgrade \(token)", exitCode: 1, message: TapTrust.refusal(tap: tap))
        }
        record("upgrade \(token)")
    }
    func uninstall(token: String, kind: PackageKind, removeData: Bool, reporter: OperationReporter) async throws {
        record("uninstall \(token)")
    }
    func adopt(token: String, kind: PackageKind, reporter: OperationReporter) async throws { record("adopt \(token)") }
    func installManager(reporter: OperationReporter) async throws {}
    func updateManager(reporter: OperationReporter) async throws {}
    func commandPreview(_ action: PackageAction, token: String, kind: PackageKind) -> String {
        base.commandPreview(action, token: token, kind: kind)
    }

    func untrustedTap(of token: String, kind: PackageKind) async -> String? {
        guard let tap = TapName.ofPackage(token) else { return nil }
        return state.withLock { $0.trusted.contains(tap) } ? nil : tap
    }
    func tapCatalog(previous: TapCatalog) async throws -> TapCatalog {
        if let catalogFailure { throw catalogFailure }
        return state.withLock { state in
            state.catalogReads += 1
            let taps = state.taps.map { tap in
                var tap = tap
                tap.isTrusted = state.trusted.contains(tap.name)
                return tap
            }
            return TapCatalog(taps: taps, refreshedAt: .now)
        }
    }
    func addTap(_ tap: TapReference, reporter: OperationReporter) async throws {
        if let refusal { throw refusal }
        state.withLock { state in
            state.calls.append("tap \(tap.name)")
            state.taps.append(HomebrewTap(name: tap.name, remote: tap.remote, isTrusted: false))
        }
    }
    func removeTap(_ name: String, reporter: OperationReporter) async throws {
        if let refusal { throw refusal }
        state.withLock { state in
            state.calls.append("untap \(name)")
            state.taps.removeAll { $0.name == name }
        }
    }
    func trustTap(_ name: String, reporter: OperationReporter) async throws {
        state.withLock { state in
            state.calls.append("trust \(name)")
            state.trusted.insert(name)
        }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct TapModelTests {
    private let openai = AppID.cask("openai/tools/openai")
    private let tart = AppID.formula("openai/tools/tart")
    private let sikarugir = AppID.cask("sikarugir-app/sikarugir/sikarugir")

    private func tapApp(_ id: AppID, name: String, version: String? = "1.0") -> CatalogApp {
        let tap = id.tap ?? ""
        return CatalogApp(id: id, kind: id.kind, name: name, version: version, offers: [
            SourceOffer(sourceID: .homebrew, sourceKind: .homebrew, sourceName: "Homebrew (\(tap))", token: id.token,
                        kind: id.kind, version: version),
        ])
    }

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

    @Test func declinedTrustLeavesTheFailureAndAsksNoMore() async throws {
        let backend = TapBackend()
        let model = model(backend)
        let first = try #require(model.install(openai))
        await model.wait(for: [first])
        #expect(model.trustRequest != nil)

        model.dismissTrustRequest()
        #expect(model.trustRequest == nil)
        #expect(model.activeOperation(for: openai) == nil)
        #expect(first.failureMessage == TapTrust.refusal(tap: "openai/tools"))
        await model.refreshInstalled()
        #expect(model.trustRequest == nil, "the same failure isn't asked about twice")
        #expect(!backend.calls.contains("trust openai/tools"))

        // Try Again asks again.
        let retry = try #require(model.install(openai))
        await model.wait(for: [retry])
        #expect(model.trustRequest?.tap == "openai/tools")
    }

    @Test func installsFromATrustedTapDontAsk() async throws {
        let backend = TapBackend(trusted: ["openai/tools"])
        let model = model(backend)
        let op = try #require(model.install(openai))
        await model.wait(for: [op])
        #expect(op.state == .succeeded)
        #expect(model.trustRequest == nil)
        #expect(backend.calls == ["install openai/tools/openai"])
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

    // MARK: Installed packages of taps

    @Test func installedTapPackagesMatchTheirEntriesAndNameTheirTap() {
        let model = model(TapBackend())
        let package = InstalledPackage(appID: sikarugir, sourceID: .homebrew, token: sikarugir.token, kind: .cask,
                                       installedVersion: "1.0",
                                       appPath: URL(fileURLWithPath: "/Applications/Sikarugir Creator.app"))
        model.installed[sikarugir] = package
        // Listed by name only; installed, the app's own name says more. The tap's offer stays.
        #expect(model.app(sikarugir)?.name == "Sikarugir Creator")
        #expect(model.app(sikarugir)?.offers.first?.token == "sikarugir-app/sikarugir/sikarugir")
        #expect(model.installedApps.contains { $0.id == sikarugir })
        #expect(model.sourceName(of: package) == "Homebrew (sikarugir-app/sikarugir)")
        // Homebrew's own cask of the same short name is another app.
        #expect(model.app(.cask("sikarugir")) == nil)

        let core = InstalledPackage(appID: .cask("firefox"), sourceID: .homebrew, token: "firefox", kind: .cask,
                                    installedVersion: "1")
        #expect(model.sourceName(of: core) == "Homebrew")
    }

    @Test func taplessInstalledPackagesGetTheirShortName() {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: TapBackend()])
        let id = AppID.formula("cameroncooke/axe/axe")
        model.installed[id] = InstalledPackage(appID: id, sourceID: .homebrew, token: id.token, kind: .formula,
                                               installedVersion: "1.6.0")
        #expect(model.app(id)?.name == "axe")
        #expect(model.app(id)?.offers.first?.sourceName == "Homebrew (cameroncooke/axe)")
    }

    @Test("An installed cask Homebrew disabled keeps why: not verified by Apple")
    func disabledInstalledCaskKeepsItsRetirement() {
        let model = HopperyModel.previewReplacing(backends: [.homebrew: TapBackend()])
        let id = AppID.cask("unnotarized-fixture")
        var package = InstalledPackage(appID: id, sourceID: .homebrew, token: id.token, kind: .cask, installedVersion: "2.0")
        package.retirement = Retirement(reason: "fails_gatekeeper_check", isDisabled: true)
        model.installed[id] = package
        let app = model.app(id)
        #expect(app?.isDeprecated == true)
        #expect(app?.retirement?.failsGatekeeper == true)
        #expect(app?.retirement?.isDisabled == true)
        // Homebrew no longer updates it: its version is the installed one.
        #expect(app?.version == "2.0")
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

    @Test func aRefusedChangeChangesNothing() async throws {
        // Safe mode refuses adding and removing taps the way this backend does.
        let refusal = BrewError.unsupported("Safe mode: Hoppery won’t change this Mac.")
        let backend = TapBackend(refusal: refusal)
        let model = model(backend)
        let error = await #expect(throws: BrewError.self) { try await model.addTap(TapReference(name: "foo/bar")) }
        #expect(error == refusal)
        #expect(backend.calls.isEmpty, "no trust without the tap")
        #expect(model.tapCatalog.taps.isEmpty)
    }

    @Test func aTapWithInstalledAppsNamesThemInsteadOfBeingRemoved() async throws {
        let backend = TapBackend(taps: [HomebrewTap(name: "openai/tools", isTrusted: true)])
        let model = model(backend)
        model.installed[tart] = InstalledPackage(appID: tart, sourceID: .homebrew, token: tart.token, kind: .formula,
                                                 installedVersion: "1.0")
        let error = await #expect(throws: BrewError.self) { try await model.removeTap("openai/tools") }
        #expect(error?.errorDescription == "Couldn’t remove openai/tools because tart comes from it. Remove that first.")
        #expect(backend.calls.isEmpty)

        model.installed[tart] = nil
        try await model.removeTap("openai/tools")
        #expect(backend.calls == ["untap openai/tools"])
    }

    // MARK: Hoppery's own source

    private let ownSource = TapReference.hoppery.name

    @Test func hopperysOwnSourceIsAddedAndTrustedOnceAndStaysRemoved() async throws {
        #expect(ownSource == "benjaminhuebner/tap")
        #expect(TapReference.hoppery.displayRemote == "https://github.com/benjaminhuebner/homebrew-tap")
        let backend = TapBackend()
        let model = model(backend)
        model.addHopperyTapIfNeeded()
        await model.hopperyTapTask?.value
        #expect(backend.calls == ["tap \(ownSource)", "trust \(ownSource)"])
        #expect(model.listedTaps.map(\.name) == [ownSource], "listed where the user removes it")
        #expect(model.tapCatalog.tap(named: ownSource)?.isTrusted == true)
        #expect(model.preferences.hasAddedHopperyTap)

        // The user removes it: no later launch brings it back.
        try await model.removeTap(ownSource)
        #expect(model.taps.isEmpty)
        model.hopperyTapTask = nil
        model.addHopperyTapIfNeeded()
        #expect(model.hopperyTapTask == nil)
        #expect(backend.calls == ["tap \(ownSource)", "trust \(ownSource)", "untap \(ownSource)"])
    }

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

    @Test func aLookAtTheManagersAddsTheOwnSourceOnlyInTheApp() async {
        // HopperyAgent's pass looks at the managers without starting the model.
        let agentBackend = TapBackend()
        let agent = model(agentBackend)
        await agent.refreshManagerStatus()
        #expect(agent.hopperyTapTask == nil && agentBackend.calls.isEmpty)

        let backend = TapBackend()
        let app = model(backend)
        app.startupTask = Task {}
        await app.refreshManagerStatus()
        await app.hopperyTapTask?.value
        #expect(backend.calls == ["tap \(ownSource)", "trust \(ownSource)"])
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

    // MARK: Reading the taps

    @Test func aFailedReadKeepsTheTaps() async {
        let kept = TapCatalog(taps: [HomebrewTap(name: "openai/tools", isTrusted: true)], refreshedAt: .distantPast)
        let model = model(TapBackend(catalogFailure: .network("offline")))
        model.tapCatalog = kept
        await model.refreshTaps()
        #expect(model.tapCatalog == kept)
    }

    @Test func tapsAreReadWhenStaleAndJoinTheCatalogInput() async {
        let backend = TapBackend(taps: [HomebrewTap(name: "openai/tools", isTrusted: true)])
        let model = model(backend)
        await model.refreshTaps()
        #expect(backend.catalogReads == 1)
        #expect(model.buildInput().tapCatalog.tap(named: "openai/tools") != nil)
        // Fresh: a catalog refresh that may use cached data doesn't read again.
        model.refreshTapsIfDue(.preferCache)
        model.refreshTapsIfDue(.cachedOnly)
        await model.refreshTaps()
        #expect(backend.catalogReads == 2, "only the explicit read")
    }
}

@Suite struct TapNameTests {
    @Test func tapReferences() {
        #expect(TapReference.parse("openai/tools") == TapReference(name: "openai/tools"))
        #expect(TapReference.parse("  OpenAI/homebrew-Tools ") == TapReference(name: "openai/tools"))
        #expect(TapReference.parse("https://github.com/Sikarugir-App/homebrew-sikarugir")
            == TapReference(name: "sikarugir-app/sikarugir", remote: "https://github.com/Sikarugir-App/homebrew-sikarugir"))
        #expect(TapReference.parse("https://github.com/openai/homebrew-tools.git")?.name == "openai/tools")
        #expect(TapReference.parse("git@github.com:openai/homebrew-tools.git")?.name == "openai/tools")
        #expect(TapReference.parse("https://git.example.com/team/brew/homebrew-apps.git")?.name == "brew/apps")
        #expect(TapReference.parse("ssh://git@example.com/team/tap.git")?.name == "team/tap")

        // Web pages and files aren't taps.
        for text in ["https://example.com/hoppery.json", "example.com/hoppery.json", "https://example.com/apps/list",
                     "https://github.com/user/repo/releases/download/1.0/app.json", "hoppery.example.com",
                     "http://github.com/openai/homebrew-tools", "file:///tmp/tap.git", "acme", ""] {
            #expect(TapReference.parse(text) == nil, "\(text)")
        }
        #expect(TapReference.parse("openai/../tools") == nil)
        #expect(TapReference.parse("-x/tools") == nil)
        #expect(TapReference(name: "openai/tools").displayRemote == "https://github.com/openai/homebrew-tools")
    }

    @Test func names() {
        #expect(TapName.ofPackage("openai/tools/tart") == "openai/tools")
        #expect(TapName.ofPackage("tart") == nil)
        #expect(TapName.ofPackage("a/b/c/d") == nil)
        #expect(TapName.shortName("openai/tools/tart") == "tart")
        #expect(TapName.shortName("openssl@3") == "openssl@3")
        #expect(AppID.cask("openai/tools/openai").tap == "openai/tools")
        #expect(AppID.cask("firefox").tap == nil)
        #expect(TapName.isCoreOrCask("Homebrew/core"))
        #expect(!TapName.isValid("openai/tools/tart"))
    }

    @Test func refusalMessages() {
        let message = TapTrust.refusal(tap: "openai/tools")
        #expect(TapTrust.tap(inRefusal: message) == "openai/tools")
        #expect(TapTrust.tap(inRefusal: "Something else went wrong.") == nil)
        #expect(!message.contains("brew"))
    }

    @Test func tapCatalogIsKeptOnDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "TapStore-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TapCatalogStore(directory: directory)
        #expect(store.load() == .empty)
        let catalog = TapCatalog(
            taps: [HomebrewTap(name: "openai/tools", remote: "https://github.com/openai/homebrew-tools", isTrusted: false,
                               formulaNames: ["openai/tools/tart"], trustedPackages: ["openai/tools/tart"])],
            details: ["openai/tools|formula": Data("{\"formulae\":[],\"casks\":[]}".utf8)],
            refreshedAt: Date(timeIntervalSince1970: 1_763_000_000))
        store.save(catalog)
        #expect(store.load() == catalog)
    }
}
