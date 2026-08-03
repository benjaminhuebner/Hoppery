//
//  StoreRouteView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.08.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Renders a `StoreRoute` pushed onto the detail navigation stack (category, collection, chart, a tap's apps,
/// developer, new apps). The app target registers it as the destination for `StoreRoute`.
public struct StoreRouteView: View {
    private let route: StoreRoute

    public init(route: StoreRoute) {
        self.route = route
    }

    public var body: some View {
        switch route {
        case .category(let category, let kind):
            CategoryDetailView(category: category, kind: kind)
        case .collection(let id):
            CollectionDetailView(collectionID: id)
        case .chart(let kind, let period):
            ChartListView(kind: kind, period: period)
        case .tap(let name):
            SourceAppsView(tap: name)
        case .developer(let name):
            DeveloperAppsView(developer: name)
        case .newApps:
            NewAppsView()
        case .sources:
            // Settings' table of sources (`SourcesView` in FeatureSettings): the app target shows it for this route.
            EmptyView()
        }
    }
}

// MARK: - Opening a page from a menu

/// Opens a list page (`StoreRoute`) in the window: the root view pushes the route onto the shown stack. A menu item
/// can't be a `NavigationLink`, so the "Open" item of a tile's context menu (Categories) calls this instead. A struct
/// instead of a bare closure, like `AppAction`: two actions always compare equal, so reading it never invalidates a
/// view.
///
/// ```swift
/// // RootView
/// .environment(\.openStoreRoute, StoreRouteAction { route in navigation.path.append(route) })
/// // A tile's menu
/// @Environment(\.openStoreRoute) private var openRoute
/// if let openRoute { Button("Open") { openRoute(route) } }
/// ```
public struct StoreRouteAction: Equatable {
    private let run: @MainActor (StoreRoute) -> Void

    public init(_ run: @escaping @MainActor (StoreRoute) -> Void) {
        self.run = run
    }

    @MainActor
    public func callAsFunction(_ route: StoreRoute) {
        run(route)
    }

    public static func == (lhs: StoreRouteAction, rhs: StoreRouteAction) -> Bool { true }
}

extension EnvironmentValues {
    /// Pushes a list page onto the window's shown stack; nil until the root view sets it (menus then leave out their
    /// "Open" item).
    @Entry public var openStoreRoute: StoreRouteAction? = nil
}

#Preview("Route: category") {
    NavigationStack {
        StoreRouteView(route: .category(.utilities, kind: .cask))
    }
    .frame(width: 1000, height: 760)
    .environment(HopperyModel.preview())
}

#Preview("Route: collection") {
    NavigationStack {
        StoreRouteView(route: .collection("developer-setup"))
    }
    .frame(width: 1000, height: 560)
    .environment(HopperyModel.preview())
}

#Preview("Route: collection of formulae outside expert mode, dark") {
    NavigationStack {
        StoreRouteView(route: .collection("cli-basics"))
    }
    .frame(width: 900, height: 480)
    .environment(HopperyModel.preview())
    .preferredColorScheme(.dark)
}

#Preview("Route: chart") {
    NavigationStack {
        StoreRouteView(route: .chart(.topCasks))
    }
    .frame(width: 1000, height: 760)
    .environment(HopperyModel.preview())
}

#Preview("Route: developer") {
    NavigationStack {
        StoreRouteView(route: .developer("Mozilla"))
    }
    .frame(width: 900, height: 420)
    .environment(HopperyModel.preview())
}

#Preview("Route: new apps") {
    NavigationStack {
        StoreRouteView(route: .newApps)
    }
    .frame(width: 900, height: 480)
    .environment(HopperyModel.preview())
}
