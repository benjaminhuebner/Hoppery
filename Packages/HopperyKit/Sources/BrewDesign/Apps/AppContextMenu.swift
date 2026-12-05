//
//  AppContextMenu.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.07.26.
//

import AppKit
import BrewCore
import SwiftUI

/// An app action set once by the root view. A struct like `OpenURLAction`, not a bare closure: closures can't be
/// compared, so an environment closure would invalidate every reader on each update. Always equal; never swapped.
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

/// An app's right-click menu, the same everywhere the app appears.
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
            Button(localized("Show Details")) { showDetails(app.id) }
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
            Button(localized("Open Website")) { NSWorkspace.shared.open(homepage) }
        }
        ShareLink(item: Self.link(for: app)) { Text("Share…", bundle: #bundle) }
        Button(localized("Copy Link")) { Clipboard.copy(Self.link(for: app).absoluteString) }
        if canUninstall(state) {
            Divider()
            Button(localized("Uninstall…"), role: .destructive) { requestUninstall(app.id) }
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
            Button(localized("Get")) { model.install(app.id) }
                .disabled(model.missingManager(for: app) != nil)
        case .update:
            Button(localized("Update")) { model.update(app.id) }
        case .open:
            Button(localized("Open")) { model.open(app.id) }
        case .cancel:
            Button(localized("Cancel")) {
                if let operation = model.activeOperation(for: app.id) { model.cancel(operation) }
            }
        case .showInFinder:
            Button(localized("Show in Finder")) { model.revealInFinder(app.id) }
        case .adopt:
            Button(localized("Keep Up to Date with Hoppery")) { model.adopt(app.id) }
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
