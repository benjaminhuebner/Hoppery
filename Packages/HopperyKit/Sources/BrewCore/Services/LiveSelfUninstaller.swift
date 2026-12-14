//
//  LiveSelfUninstaller.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 25.11.26.
//

import AppKit
import Foundation

/// Hoppery's files outside its app, by exact path, for Uninstall Hoppery. Nothing is matched by a pattern.
/// Hoppery writes no log files of its own; `~/Library/Logs/Homebrew` is Homebrew's.
public struct HopperyFiles: Sendable, Equatable {
    public var home: URL
    /// `PrivilegedHelper.passwordKeychain`; tests name a file that doesn't exist, so they never touch the real one.
    public var passwordKeychain: URL

    public init(home: URL = ShellEnvironment.homeDirectory, passwordKeychain: URL = PrivilegedHelper.passwordKeychain) {
        self.home = home
        self.passwordKeychain = passwordKeychain
    }

    /// The preferences domain of Hoppery and HopperyAgent (the agent reads the app's settings).
    public static let preferencesDomain = HopperyCode.appIdentifier

    /// `~/Library/Application Support/Hoppery`: sources, housekeeping and updater records, the askpass program, the
    /// maintenance lock.
    public var applicationSupport: URL { library("Application Support/Hoppery") }

    /// `~/Library/Preferences/com.benjaminhuebner.Hoppery.plist`. The domain is removed first; the file goes only
    /// if cfprefsd left it behind.
    public var preferencesFile: URL { library("Preferences/\(Self.preferencesDomain).plist") }

    /// The user's data, moved to the Trash so it can be put back.
    public var movedToTrash: [URL] { [applicationSupport] }

    /// Deleted: what is recreated on demand, and the settings.
    public var deleted: [URL] {
        let app = HopperyCode.appIdentifier
        let agent = HopperyCode.agentIdentifier
        return [
            // Catalog data, icons, screenshots and the URL cache.
            library("Caches/\(app)"),
            library("Caches/\(agent)"),
            // URLSession's HSTS and cookie storage.
            library("HTTPStorages/\(app)"),
            library("HTTPStorages/\(app).binarycookies"),
            library("HTTPStorages/\(agent)"),
            library("HTTPStorages/\(agent).binarycookies"),
            library("Saved Application State/\(app).savedState"),
            preferencesFile,
        ]
    }

    /// Removes the helper's keychain items by service name as root, for when the helper can't (not allowed, or not
    /// answering). `security` deletes one item per call.
    public var removePasswordScript: String {
        let keychain = ShellCommand.quote(passwordKeychain.path)
        let service = ShellCommand.quote(PrivilegedHelper.passwordService)
        return "while /usr/bin/security delete-generic-password -s \(service) \(keychain) >/dev/null 2>&1; do :; done"
    }

    private func library(_ path: String) -> URL {
        home.appending(path: "Library/\(path)")
    }
}

/// Removes Hoppery from this Mac for real (Release builds); `SelfUninstallStep` has the order. Each part is a
/// closure, so tests run the steps against fakes.
public struct LiveSelfUninstaller: SelfUninstalling {
    var system: any SystemIntegrating
    var files: HopperyFiles
    var askHelper: @Sendable (PrivilegedHelper.Request) async throws -> PrivilegedHelper.Reply = {
        try await PrivilegedHelper.send($0)
    }
    var runAsAdministrator: @Sendable (_ script: String, _ prompt: String) async throws -> Void = {
        _ = try await AdminRunner.run($0, prompt: $1)
    }
    /// Whether the helper keeps a password in that keychain. Only the item's name is looked at, never its secret, so
    /// macOS asks nothing.
    var keychainHasPassword: @Sendable (_ keychain: URL) async -> Bool = {
        await LiveSelfUninstaller.keychainHasPassword(in: $0)
    }
    var hopperyAddedTouchID: @Sendable () -> Bool = { TouchIDSudo.isEnabledByHoppery }
    var moveToTrash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    var removePreferences: @Sendable (_ domain: String) -> Void = { LiveSelfUninstaller.removePreferencesDomain($0) }
    var moveAppToTrash: @Sendable () async throws -> Void = { try await LiveSelfUninstaller.recycleRunningApp() }
    /// How long the last step waits for cfprefsd to write the emptied preferences domain.
    var preferencesWriteTimeout: Duration = .seconds(15)

    public func plan() async -> [SelfUninstallStep] {
        let keepsPassword = await keychainHasPassword(files.passwordKeychain)
        return SelfUninstallStep.allCases.filter { step in
            switch step {
            case .updater: isRegistered(.updater)
            case .savedPassword: isRegistered(.helper) || keepsPassword
            case .touchID: hopperyAddedTouchID()
            case .helper: isRegistered(.helper)
            case .userFiles, .application: true
            }
        }
    }

    public func perform(_ step: SelfUninstallStep) async throws {
        switch step {
        case .updater: try await unregister(.updater)
        case .savedPassword: try await removeSavedPasswords()
        case .touchID: try await removeTouchID()
        case .helper: try await unregister(.helper)
        case .userFiles: try removeUserFiles()
        case .application:
            try await moveAppToTrash()
            // Once more, last: anything written since the previous step recreates the preferences file.
            let emptied = Date()
            removePreferences(HopperyFiles.preferencesDomain)
            await deletePreferencesFile(writtenSince: emptied)
        }
    }

    // MARK: Steps

    private func isRegistered(_ item: BackgroundItem) -> Bool {
        switch system.status(of: item) {
        case .enabled, .requiresApproval: true
        case .notRegistered, .unavailable: false
        }
    }

    private func unregister(_ item: BackgroundItem) async throws {
        guard isRegistered(item) else { return }
        try await system.unregister(item)
    }

    private func removeSavedPasswords() async throws {
        if isRegistered(.helper) {
            do {
                _ = try await askHelper(.forgetAllPasswords)
            } catch let error where error.isCancellation {
                throw error
            } catch {
                // Not allowed, or not answering: the script below.
            }
        }
        guard await keychainHasPassword(files.passwordKeychain) else { return }
        try await runAsAdministrator(files.removePasswordScript,
                                     String(localized: "Hoppery wants to remove the password its helper saved.",
                                            bundle: #bundle))
        if await keychainHasPassword(files.passwordKeychain) {
            throw BrewError.unsupported(String(localized: "Couldn’t remove the saved password.", bundle: #bundle))
        }
    }

    private func removeTouchID() async throws {
        guard hopperyAddedTouchID() else { return }
        try await runAsAdministrator(TouchIDSudo.disableScript,
                                     String(localized: "Hoppery wants to remove the Touch ID setting it added.",
                                            bundle: #bundle))
        if hopperyAddedTouchID() {
            throw BrewError.unsupported(String(localized: "Couldn’t remove the Touch ID setting Hoppery added.",
                                               bundle: #bundle))
        }
    }

    /// Application Support to the Trash, then the preferences domain, then the rest, each by its exact path. The first
    /// item that can't be removed stops the step.
    private func removeUserFiles() throws {
        for url in files.movedToTrash where Self.exists(url) {
            do {
                try moveToTrash(url)
            } catch {
                // macOS's own reason would say the same sentence again ("“x” couldn’t be moved to the Trash …").
                throw BrewError.unsupported(String(localized: "Couldn’t move Hoppery’s data to the Trash. Try again.",
                                                   bundle: #bundle))
            }
        }
        removePreferences(HopperyFiles.preferencesDomain)
        for url in files.deleted where Self.exists(url) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                throw BrewError.unsupported(String(localized: "Couldn’t delete Hoppery’s data. Try again.",
                                                   bundle: #bundle))
            }
        }
    }

    // MARK: Live parts

    /// Whether anything is at `url`, a link that points nowhere included (`lstat`, links aren't followed).
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// Empties the domain through cfprefsd, which writes it out as an empty file seconds later. The key set first
    /// makes sure the domain changes, so that write comes even when the domain was empty already.
    static func removePreferencesDomain(_ domain: String) {
        CFPreferencesSetAppValue("Hoppery.isUninstalling" as CFString, kCFBooleanTrue, domain as CFString)
        CFPreferencesAppSynchronize(domain as CFString)
        UserDefaults.standard.removePersistentDomain(forName: domain)
        CFPreferencesAppSynchronize(domain as CFString)
    }

    /// cfprefsd never deletes a domain's file, and a file deleted before its write of the emptied domain comes back.
    /// So the file goes once it holds that write, or after `preferencesWriteTimeout`.
    private func deletePreferencesFile(writtenSince start: Date) async {
        let file = files.preferencesFile
        let clock = ContinuousClock()
        let deadline = clock.now + preferencesWriteTimeout
        while clock.now < deadline, !Self.holdsEmptyDomain(file, writtenSince: start) {
            try? await Task.sleep(for: .milliseconds(200))
        }
        if Self.exists(file) { try? FileManager.default.removeItem(at: file) }
    }

    static func holdsEmptyDomain(_ file: URL, writtenSince start: Date) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date, modified >= start,
              let data = try? Data(contentsOf: file),
              let domain = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        return domain.isEmpty
    }

    /// `security find-generic-password` for the helper's service in that keychain: status 0 when an item is there.
    /// Without `-g` or `-w` it reads the item's name only, which every account may.
    static func keychainHasPassword(in keychain: URL) async -> Bool {
        guard FileManager.default.fileExists(atPath: keychain.path) else { return false }
        let command = ShellCommand(executable: "/usr/bin/security",
                                   arguments: ["find-generic-password", "-s", PrivilegedHelper.passwordService, keychain.path])
        return (try? await ProcessRunner.run(command).succeeded) ?? false
    }

    /// Moves the running Hoppery.app to the Trash. Only Hoppery's own bundle: never whatever else runs this code.
    static func recycleRunningApp() async throws {
        let bundle = Bundle.main
        let app = HopperyCode.appBundleURL
        guard bundle.bundleIdentifier == HopperyCode.appIdentifier, app.pathExtension == "app" else {
            throw BrewError.unsupported(String(
                localized: "Couldn’t find Hoppery to move it to the Trash. Drag it from your Applications folder to the Trash instead.",
                bundle: #bundle))
        }
        guard exists(app) else { return }
        do {
            _ = try await NSWorkspace.shared.recycle([app])
        } catch {
            let folder = FileManager.default.displayName(atPath: app.deletingLastPathComponent().path)
            throw BrewError.unsupported(String(
                localized: "Couldn’t move Hoppery to the Trash. Drag it from the \(folder) folder to the Trash instead.",
                bundle: #bundle, comment: "%@ is a folder’s name, such as Applications."))
        }
    }
}

extension LiveSelfUninstaller {
    /// The real thing: `SMAppService` through `system`, the helper, `AdminRunner`, the user's home folder.
    public init(system: any SystemIntegrating) {
        self.system = system
        self.files = HopperyFiles()
    }
}
