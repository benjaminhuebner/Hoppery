//
//  AppContextMenu.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.07.26.
//

import AppKit
import BrewCore
import SwiftUI

/// Something done to one app from anywhere in the window, set once by the root view. A struct like `OpenURLAction`
/// rather than a bare closure: closures can't be compared, so an environment value holding one would invalidate
/// every view that reads it on each update. Two actions always compare equal; the root view never swaps them.
///
/// ```swift
/// @Environment(\.showAppDetails) private var showDetails
/// Button("Show Details") { showDetails(app.id) }
/// ```
public struct AppAction: Equatable {
    private let run: @MainActor (AppID) -> Void

    public init(_ run: @escaping @MainActor (AppID) -> Void) {
        self.run = run
    }

    @MainActor
    public func callAsFunction(_ id: AppID) {
        run(id)
    }

    public static func == (lhs: AppAction, rhs: AppAction) -> Bool { true }
}

extension EnvironmentValues {
    /// Opens an app's product page; for context menus, whose items can't be a `NavigationLink`.
    @Entry public var showAppDetails = AppAction { _ in }

    /// Asks to uninstall an app: the root view shows the uninstall confirmation for it.
    @Entry public var requestUninstall = AppAction { _ in }
}

extension View {
    /// Sets an app action from a closure: `.environment(\.requestUninstall) { id in … }`.
    public func environment(
        _ keyPath: WritableKeyPath<EnvironmentValues, AppAction>, _ run: @escaping @MainActor (AppID) -> Void
    ) -> some View {
        environment(keyPath, AppAction(run))
    }
}

/// What a right-click on an app offers, the same everywhere the app appears, in groups:
///
/// 1. Show Details (left out on the app's own page)
/// 2. What its button would do (Get | Update + Open | Open | Cancel), Show in Finder (installed Mac apps),
///    Keep Up to Date with Hoppery (an app installed by hand that Homebrew could manage)
/// 3. Open Website, Share…, Copy Link
/// 4. Uninstall… (installed and not busy)
public struct AppContextMenu: View {
    let app: CatalogApp
    let showsDetails: Bool

    @EnvironmentModel private var model
    @Environment(\.showAppDetails) private var showDetails
    @Environment(\.requestUninstall) private var requestUninstall

    /// - Parameter showsDetails: offer "Show Details" (false on the app's own page).
    public init(app: CatalogApp, showsDetails: Bool = true) {
        self.app = app
        self.showsDetails = showsDetails
    }

    public var body: some View {
        let state = model.installState(for: app.id)
        let actions = stateActions(state)
        if showsDetails {
            Button("Show Details") { showDetails(app.id) }
            Divider()
        }
        // Can be empty (an installed command line tool): then no divider, so two never stand in a row.
        if !actions.isEmpty {
            ForEach(actions, id: \.self) { action in
                button(for: action)
            }
            Divider()
        }
        if let homepage = app.homepage {
            Button("Open Website") { NSWorkspace.shared.open(homepage) }
        }
        ShareLink(item: Self.link(for: app)) { Text("Share…") }
        Button("Copy Link") { Clipboard.copy(Self.link(for: app).absoluteString) }
        if canUninstall(state) {
            Divider()
            Button("Uninstall…", role: .destructive) { requestUninstall(app.id) }
        }
    }

    private enum StateAction: Hashable {
        case get, update, open, cancel, showInFinder, adopt
    }

    private func stateActions(_ state: InstallState) -> [StateAction] {
        var actions: [StateAction] = []
        switch state {
        case .notInstalled:
            actions.append(.get)
        case .updateAvailable:
            actions.append(.update)
            if !app.isCommandLine { actions.append(.open) }
        case .installed, .installedExternally:
            if !app.isCommandLine { actions.append(.open) }
        case .queued, .working:
            if model.activeOperation(for: app.id) != nil { actions.append(.cancel) }
        }
        if isInstalledMacApp(state) {
            actions.append(.showInFinder)
        }
        if state == .installedExternally, app.kind == .cask, model.managerStatus[.homebrew]?.isInstalled == true {
            actions.append(.adopt)
        }
        return actions
    }

    @ViewBuilder
    private func button(for action: StateAction) -> some View {
        switch action {
        case .get:
            Button("Get") { model.install(app.id) }
                .disabled(model.missingManager(for: app) != nil)
        case .update:
            Button("Update") { model.update(app.id) }
        case .open:
            Button("Open") { model.open(app.id) }
        case .cancel:
            Button("Cancel") {
                if let operation = model.activeOperation(for: app.id) { model.cancel(operation) }
            }
        case .showInFinder:
            Button("Show in Finder") { model.revealInFinder(app.id) }
        case .adopt:
            Button("Keep Up to Date with Hoppery") { model.adopt(app.id) }
        }
    }

    private func isInstalledMacApp(_ state: InstallState) -> Bool {
        guard !app.isCommandLine else { return false }
        switch state {
        case .installed, .updateAvailable, .installedExternally: return true
        default: return false
        }
    }

    // Installed by Homebrew or zerobrew and not busy.
    private func canUninstall(_ state: InstallState) -> Bool {
        switch state {
        case .installed, .updateAvailable: true
        default: false
        }
    }

    /// The link Share and Copy Link pass on: the app's website, or its page on formulae.brew.sh.
    public static func link(for app: CatalogApp) -> URL {
        app.homepage ?? URL(string: "https://formulae.brew.sh/\(app.isCommandLine ? "formula" : "cask")/\(app.id.token)")!
    }
}

extension View {
    public func appContextMenu(_ app: CatalogApp) -> some View {
        contextMenu { AppContextMenu(app: app, showsDetails: true) }
    }
}
