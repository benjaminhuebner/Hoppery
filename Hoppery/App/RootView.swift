//
//  RootView.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.07.26.
//

import AppKit
import BrewCore
import BrewDesign
import FeatureDetail
import FeatureLibrary
import FeatureOnboarding
import FeatureSettings
import FeatureStore
import SwiftUI

/// The main window: the sidebar and a navigation stack for the selected destination.
///
/// Pages draw their own large titles, so the toolbar shows no title; it holds the back button, the search field in
/// the middle, the page's own items and, always last, the activity indicator. "Uninstall…" in any app's context menu
/// asks here (`requestUninstall`).
struct RootView: View {
    @EnvironmentModel private var model
    @Environment(AppNavigation.self) private var navigation
    @Environment(AppListTransfer.self) private var appLists
    @State private var showsOnboarding = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var launchFocus = LaunchSearchFocus()
    /// The sidebar's width on screen, as `SidebarWidthPin` measures it; on macOS 26.4.1 it can stay wider than 220 pt.
    @State private var sidebarWidth = SidebarWidthPin.width
    @AppStorage(RootView.consoleHeightKey) private var consoleHeight = ConsolePanel.defaultHeight
    /// The full-window screenshot viewer that product page galleries open.
    @State private var screenshotViewer = ScreenshotViewerState()
    /// An app someone chose Uninstall… for in its context menu, while the confirmation shows.
    @State private var uninstallRequest: UninstallRequest?
    /// The toolbar's activity indicator: every page declares it (`canvasPage`), and they all share this.
    @State private var activity = ActivityIndicatorState()

    /// Where the console's height is remembered between launches.
    fileprivate static let consoleHeightKey = "Hoppery.consoleHeight"

    /// Shows another Mac's list from iCloud when nothing else is on screen, once per installation and only when the
    /// onboarding's last page couldn't offer it because iCloud brought the list later (`cloudListToOffer`).
    private func offerCloudList() {
        guard !showsOnboarding, appLists.opened == nil, !model.selfUninstall.isRequested,
              let mac = model.cloudListToOffer else { return }
        model.markCloudListsOffered()
        appLists.opened = AppListTransfer.OpenedList(cloudMac: mac)
    }

    // Split in three parts so the type checker can take each on its own.
    var body: some View {
        lifecycle(presentations(window))
    }

    /// The split view with the console, the screenshot viewer, the search field and the toolbar.
    private var window: some View {
        @Bindable var navigation = navigation
        // Set on each page itself (`canvasPage`): a pushed page doesn't reliably see environment values set around
        // the navigation stack.
        let page = PageEnvironment(
            activity: activity,
            showAppDetails: AppAction { id in navigation.path.append(id) },
            openStoreRoute: StoreRouteAction { route in navigation.path.append(route) },
            requestUninstall: AppAction { id in uninstallRequest = UninstallRequest(appIDs: [id]) }
        )

        return NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar()
                // 220 pt on screen: `SidebarWidthPin` holds it, SwiftUI alone lays it out at 230.
                .navigationSplitViewColumnWidth(min: SidebarWidthPin.width, ideal: SidebarWidthPin.width, max: SidebarWidthPin.width)
                .background {
                    SidebarWidthPin(launchFocus: launchFocus) { width in
                        if sidebarWidth != width { sidebarWidth = width }
                    }
                }
                // The sidebar is always there.
                .toolbar(removing: .sidebarToggle)
        } detail: {
            // Each stack writes only into its own path: the search's stack, taken down when the query is cleared,
            // must not empty the destination that shows again.
            NavigationStack(path: navigation.binding(for: navigation.currentStack)) {
                DetailRoot()
                    .canvasPage(page)
                    #if DEBUG
                    .modifier(DebugRequestUninstall())
                    #endif
                    .navigationDestination(for: AppID.self) { id in
                        AppDetailView(appID: id)
                            .canvasPage(page)
                    }
                    .navigationDestination(for: StoreRoute.self) { route in
                        Group {
                            // The table of sources lives with Settings' views (FeatureSettings), which FeatureStore
                            // can't show.
                            if route == .sources {
                                SourcesView()
                            } else {
                                StoreRouteView(route: route)
                            }
                        }
                            // A fresh page per route, never one carried over from another category or source.
                            .id(route)
                            .canvasPage(page)
                    }
            }
            // A stack of its own per destination: switching shows the new one's start page without a push or pop
            // animation.
            .id(navigation.stackID)
            // The swap itself is never animated either (a second guard beside the sidebar's own).
            .animation(nil, value: navigation.stackID)
            .environment(\.showAppDetails, page.showAppDetails)
            // "Open" in a list page's context menu (a Categories tile): pushes it onto the shown stack.
            .environment(\.openStoreRoute, page.openStoreRoute)
            // "Uninstall…" in any app's context menu: the same confirmation as Installed's.
            .environment(\.requestUninstall, page.requestUninstall)
            // The toast sits at the top center of the detail column, not of the window.
            .brewBanner()
            // No `.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)`: it switches off the scroll edge
            // effect, so pages would slide sharply under the search field.
        }
        // Expert mode's console sits on the split view, not inside the navigation stack: a pushed page takes the
        // whole detail column, so a view beside the stack would vanish behind it. Each page keeps the console's
        // height free (`canvasPage`).
        .overlay(alignment: .bottom) {
            if model.preferences.expertMode {
                ConsolePanel(isExpanded: $navigation.showsConsole, height: $consoleHeight)
                    .padding(.leading, sidebarWidth)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(Theme.Motion.smooth, value: navigation.showsConsole)
        .animation(Theme.Motion.smooth, value: model.preferences.expertMode)
        .environment(\.screenshotViewer, screenshotViewer)
        .overlay { ScreenshotViewerOverlay(state: screenshotViewer) }
        // The viewer belongs to the page it was opened on.
        .onChange(of: navigation.path) { screenshotViewer.dismiss() }
        .onChange(of: navigation.selection) { screenshotViewer.dismiss() }
        .modifier(ToolbarSearch(text: $navigation.searchText))
    }

    /// The onboarding and the sheets the window shows.
    private func presentations(_ content: some View) -> some View {
        content
            .modifier(QuitTakesOnboardingDown(isShown: $showsOnboarding))
            .sheet(isPresented: $showsOnboarding) {
                OnboardingView(resuming: model.preferences, onChooseApps: { mac in
                    // The list opens as soon as the onboarding is gone (the sheet below waits for it).
                    appLists.opened = AppListTransfer.OpenedList(cloudMac: mac)
                }) { showsOnboarding = false }
                    .interactiveDismissDisabled()
                    // Over the onboarding while it's up; a sheet under it couldn't be answered.
                    .blockerPrompt()
            }
            // A package manager that can't run until the user agrees to something (Xcode's license agreement). The
            // sheets with their own prompt (onboarding, a list of apps being installed) ask over themselves.
            .blockerPrompt(isActive: !showsOnboarding && appLists.opened == nil)
            // An app list from another Mac (File menu, On Other Macs, a double-clicked file). It waits for the
            // onboarding: on a new Mac the list is often opened before Homebrew is set up.
            .sheet(item: Binding(
                get: { showsOnboarding ? nil : appLists.opened },
                set: { if $0 == nil, !showsOnboarding { appLists.opened = nil } }
            )) { opened in
                AppListImportSheet(opened: opened)
                    .environment(model)
            }
            .sheet(item: $uninstallRequest) { request in
                UninstallConfirmation(appIDs: request.appIDs)
                    .environment(model)
            }
            .onOpenURL { url in
                if url.isFileURL { appLists.open(url, model: model) }
            }
            // Another Mac's list in iCloud, offered once, as soon as iCloud brought it and nothing else is up.
            .onChange(of: model.cloudListToOffer?.id, initial: true) { offerCloudList() }
            .onChange(of: showsOnboarding) { offerCloudList() }
            .onChange(of: appLists.opened == nil) { offerCloudList() }
            // Uninstall Hoppery (Settings → Advanced, the app menu): on this window, which is tall enough for the sheet.
            .sheet(isPresented: Binding(
                get: { model.selfUninstall.isRequested && !showsOnboarding },
                // Only a dismissal by the user arrives here (Escape); the sheet can't be dismissed while steps run.
                set: { if !$0 { model.dismissSelfUninstall() } }
            )) {
                UninstallHopperySheet()
                    .environment(model)
                    .interactiveDismissDisabled(model.selfUninstall.phase == .running || model.selfUninstall.phase == .finished)
            }
    }

    /// Launch, focus, page requests from other windows, and the views that watch the window's events.
    private func lifecycle(_ content: some View) -> some View {
        content
            // Closing this window quits Hoppery (`MainWindowLifecycle`); a click outside the search field ends
            // typing in it (`SearchFocusRelease`).
            .background {
                MainWindowObserver()
                // Nothing of the window's chrome stands over the screenshot viewer but the traffic lights.
                WindowToolbarVisibility(isHidden: screenshotViewer.hidesWindowToolbar)
                SearchFocusRelease()
                BackGestures(goBack: { navigation.goBack() }, goForward: { navigation.goForward() })
            }
            .onAppear { launchFocus.start() }
            .task {
                // A window opened by Window → Welcome to Hoppery (after the main window was closed) shows it at
                // once: the request was made before this window existed, so `onChange` below never sees it change.
                showsOnboarding = !model.preferences.hasCompletedOnboarding || model.isOnboardingRequested
                #if DEBUG
                if LaunchOptions.showsOnboarding { showsOnboarding = true }
                #endif
                // The same for a page Settings asked for (a source's Show Apps).
                if let route = model.takePageRequest() { navigation.open(route) }
                await model.start()
            }
            .onChange(of: model.isOnboardingRequested) { _, requested in
                if requested { showsOnboarding = true }
            }

            // Settings → Sources → Show Apps: the source's page, over whatever the window shows.
            .onChange(of: model.pageRequest) { _, request in
                if request != nil, let route = model.takePageRequest() { navigation.open(route) }
            }
            // The window never shows a destination the sidebar no longer has: expert mode was turned off (the
            // formulae's pages, Homebrew) or the last list of another Mac was removed. It shows the nearest one
            // that is still there.
            .onChange(of: SidebarContents(model: model)) { _, contents in
                guard !contents.contains(navigation.selection) else { return }
                navigation.show(contents.replacement(for: navigation.selection))
            }
            // ⌘F: the search field is AppKit's, reached through the window's first responder (`ToolbarSearch`).
            .onChange(of: navigation.searchFocusRequest) { _, _ in
                ToolbarSearchFocus.focus()
            }
            // Opening a page (a result, a lockup, See All) ends typing in the search field, as a click elsewhere does
            // (`SearchFocusRelease`); the query and its results stay. Only a push: typing never pushes.
            .onChange(of: navigation.path.count) { old, new in
                guard new > old else { return }
                SearchFocusRelease.release()
            }
            // The sidebar can't be hidden (⌃⌘S): it always comes back.
            .onChange(of: columnVisibility) { _, visibility in
                if visibility != .all { columnVisibility = .all }
            }
            #if DEBUG
            .modifier(DebugLaunchActions())
            #endif
    }
}

/// Hides the window's toolbar while the screenshot viewer is open. AppKit's own toolbar switch, so the traffic lights
/// stay: SwiftUI's `.toolbarVisibility(.hidden, for: .windowToolbar)` hides the whole title bar. Bounded: it acts once
/// per change, after SwiftUI's update, and only when the toolbar's visibility differs from what is asked.
private struct WindowToolbarVisibility: NSViewRepresentable {
    let isHidden: Bool

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ view: NSView, context: Context) {
        let hidden = isHidden
        DispatchQueue.main.async { [weak view] in
            guard let toolbar = view?.window?.toolbar, toolbar.isVisible == hidden else { return }
            toolbar.isVisible = !hidden
        }
    }
}

/// The root page of the detail stack: search results while a query is typed, otherwise the selected destination.
///
/// Every destination has its own identity: two pinned categories render through the same view type, and without it
/// the next one would take over the previous one's scroll position, sort choice and, for a frame, its apps.
private struct DetailRoot: View {
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        if navigation.isSearching {
            SearchPage()
        } else {
            page(navigation.selection)
                .id(navigation.selection)
        }
    }

    @ViewBuilder
    private func page(_ item: SidebarItem) -> some View {
        switch item {
        case .discover: DiscoverView()
        case .charts(let kind): ChartsView(kind: kind)
        case .categories(let kind): CategoriesView(kind: kind)
        case .updates: UpdatesView()
        case .installed: InstalledView()
        case .otherMacs: OtherMacsView()
        case .category(let category, let kind): StoreRouteView(route: .category(category, kind: kind))
        case .homebrew: HomebrewView()
        }
    }
}

/// While the onboarding is up, a quit request takes it down first (`AppDelegate.quit`): AppKit drops a quit while a
/// sheet is attached.
private struct QuitTakesOnboardingDown: ViewModifier {
    @Binding var isShown: Bool

    func body(content: Content) -> some View {
        content.onChange(of: isShown, initial: true) { _, shown in
            if shown {
                let onboarding = $isShown
                AppDelegate.hideOnboardingForQuit = { onboarding.wrappedValue = false }
            } else {
                AppDelegate.hideOnboardingForQuit = nil
            }
        }
    }
}

/// The search results page. Reads the query here, so a keystroke re-renders only this page.
private struct SearchPage: View {
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        // Clear Search empties the toolbar's field itself: it is AppKit's, which `dismissSearch` doesn't reach.
        SearchResultsView(query: navigation.searchText, clearSearch: { navigation.searchText = "" })
    }
}

/// What the window hands every page of the detail column.
private struct PageEnvironment {
    /// The toolbar's activity indicator, shared by every page's item.
    let activity: ActivityIndicatorState
    let showAppDetails: AppAction
    let openStoreRoute: StoreRouteAction
    let requestUninstall: AppAction
}

extension View {
    /// Fills the detail column with the window background, keeps the console's height free, sets the page's app
    /// actions and declares the toolbar's activity indicator.
    fileprivate func canvasPage(_ page: PageEnvironment) -> some View {
        modifier(CanvasPage(page: page))
    }
}

private struct CanvasPage: ViewModifier {
    let page: PageEnvironment

    @EnvironmentModel private var model
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.openWindow) private var openWindow
    @AppStorage(RootView.consoleHeightKey) private var consoleHeight = ConsolePanel.defaultHeight

    func body(content: Content) -> some View {
        let inset = model.preferences.expertMode
            ? ConsolePanel.coveredHeight(isExpanded: navigation.showsConsole, height: consoleHeight) : 0
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaPadding(.bottom, inset)
            .background { BrewWindowBackground() }
            .environment(\.showAppDetails, page.showAppDetails)
            .environment(\.openStoreRoute, page.openStoreRoute)
            .environment(\.requestUninstall, page.requestUninstall)
            // The activity indicator must be the toolbar's trailing-most item. SwiftUI lists a view's toolbar items
            // before those of the views inside it and an overlay's after its content's, and a pushed page shows only
            // its own items, so each page declares it in a zero-sized overlay outside its own toolbar.
            .overlay(alignment: .topLeading) {
                Color.clear
                    .frame(width: 0, height: 0)
                    .toolbar {
                        ActivityToolbarItem(
                            model: model,
                            state: page.activity,
                            showLog: { openWindow(id: AppWindow.activityLog) },
                            showApp: { id in navigation.path.append(id) }
                        )
                    }
            }
    }
}

#Preview("Main window · light") {
    RootView()
        .environment(HopperyModel.preview())
        .environment(AppNavigation())
        .environment(AppListTransfer())
        .frame(width: 1240, height: 820)
        .preferredColorScheme(.light)
}

#Preview("Main window · dark") {
    RootView()
        .environment(HopperyModel.preview())
        .environment(AppNavigation())
        .environment(AppListTransfer())
        .frame(width: 1240, height: 820)
        .preferredColorScheme(.dark)
}
