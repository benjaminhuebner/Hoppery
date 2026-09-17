//
//  LaunchOptions.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.09.26.
//

#if DEBUG
import AppKit
import BrewCore
import BrewDesign
import FeatureLibrary
import Foundation
import SwiftUI

/// Development launch arguments (DEBUG builds only), read from the argument domain of `UserDefaults`:
///
///     -page discover|charts|categories|formulacharts|formulacategories|updates|installed|othermacs|homebrew|
///           activity|category:<id>     (the formulae's pages and homebrew need expert mode)
///     -route trending|top|new|sources|collection:<id>|developer:<name>|tap:<user/repo>   pushes that page
///     -open cask:firefox          pushes that product page
///     -search text                starts with that query in the search field
///     -debugOpenSettings YES      opens the Settings window at launch
///     -scrollY 900                scrolls the main page down by that many points after `-scrollDelay` seconds (4)
///     -debugAppearance light|dark forces that appearance
///     -onboardingStep 0…5         shows the onboarding at that step, without resetting the preferences
///     -safeMode YES               read-only backends (see `SafeMode`)
///     -safeModeOutcome success    a simulated install ends like a finished one (still installs nothing)
///     -debugXcodeLicense YES      Homebrew reports Xcode's license as not accepted until Agree is pressed
///     -debugHomebrewNotice permissions|tools|toolsOutdated|xcode|macos|intel
///                                 safe mode: Homebrew's health check reports that notice until its button ran
///     -debugAppManagement allowed|notAllowed|cannotTell
///                                 safe mode: what the App Management check reports
///     -debugSidebarNeverSettles YES   the sidebar never reaches its width, as on macOS 26.4.1 (`SidebarWidthPin`)
///     -importApps /path/List.hoppery   opens that app list as if it was double-clicked
///     -debugCloudLists YES        two other Macs' lists in iCloud, kept in memory
///     -debugBanner done|info|problem   shows a sample toast after `-debugBannerDelay` seconds (3)
///     -debugInstall cask:firefox  safe mode: plays an install of that app once the catalog is loaded (refused at
///                                 the end, or finished with `-safeModeOutcome success`)
///     -debugPreparing 6           safe mode: a played install stays in "Preparing" that many seconds instead of 1.4
///     -debugRequestUninstall cask:firefox   asks to uninstall that app as its context menu's "Uninstall…" does
///     -debugLooksActive YES       the windows draw as the active app's key window (`DebugLooksActive`)
///     -debugLightRows 10          pages count as scrolling for that many seconds (`DebugLightRows`)
///     -autoScroll YES             the page scrolls down and up, for profiling (`DebugAutoScroll`)
///
/// Read in the package: `-onboardingAutoAdvance 4`, `-onboardingScreenHeight 560`, `-Hoppery.settingsTab
/// general|updates|permissions|sources|advanced`, `-debugOpenViewer <n>` and `-debugCloseViewer <seconds>`
/// (`ScreenshotGallery`), `-debugHideHeroArrows YES`, `-debugMarkPillPictures YES` (`PillStandIn`). Preferences can
/// be set the same way, e.g. `-Hoppery.expertMode YES`, `-Hoppery.showsConsole YES`.
///
/// A running Debug instance also answers distributed notifications: `DebugSnapshot` writes pictures of its windows,
/// `DebugClick` clicks into its main window and `DebugScroll` scrolls there.
enum LaunchOptions {
    nonisolated private static var defaults: UserDefaults { .standard }

    static var page: String? { defaults.string(forKey: "page") }
    static var openAppID: String? { defaults.string(forKey: "open") }
    static var search: String? { defaults.string(forKey: "search") }
    static var route: String? { defaults.string(forKey: "route") }
    static var opensSettings: Bool { defaults.bool(forKey: "debugOpenSettings") }
    static var opensActivityLog: Bool { page == "activity" }
    static var scrollY: CGFloat { CGFloat(defaults.double(forKey: "scrollY")) }
    static var scrollDelay: Double { defaults.object(forKey: "scrollDelay") == nil ? 4 : defaults.double(forKey: "scrollDelay") }
    static var appearance: String? { defaults.string(forKey: "debugAppearance") }
    /// The step itself is read by `OnboardingView`.
    static var showsOnboarding: Bool { defaults.object(forKey: "onboardingStep") != nil }
    static var sidebarNeverSettles: Bool { defaults.bool(forKey: "debugSidebarNeverSettles") }
    static var safeMode: Bool { defaults.bool(forKey: "safeMode") }
    static var importAppsPath: String? { defaults.string(forKey: "importApps") }
    static var bannerKind: BannerMessage.Kind? {
        switch defaults.string(forKey: "debugBanner") {
        case "done": .done
        case "info": .info
        case "problem": .problem
        default: nil
        }
    }
    static var bannerDelay: Double {
        defaults.object(forKey: "debugBannerDelay") == nil ? 3 : defaults.double(forKey: "debugBannerDelay")
    }
    static var installAppID: String? { defaults.string(forKey: "debugInstall") }
    static var requestUninstallAppID: String? { defaults.string(forKey: "debugRequestUninstall") }

    // Read by the safe-mode services, which run off the main actor.

    nonisolated static var safeModeOutcome: String? { defaults.string(forKey: "safeModeOutcome") }
    nonisolated static var preparingSeconds: Double {
        defaults.object(forKey: "debugPreparing") == nil ? 1.4 : defaults.double(forKey: "debugPreparing")
    }
    nonisolated static var simulatesXcodeLicense: Bool { defaults.bool(forKey: "debugXcodeLicense") }
    nonisolated static var homebrewNotice: String? { defaults.string(forKey: "debugHomebrewNotice") }
    /// Without it, safe mode's App Management check reports "can't tell"; nothing is opened for the check.
    nonisolated static var appManagement: String? { defaults.string(forKey: "debugAppManagement") }
    nonisolated static var debugCloudLists: Bool { defaults.bool(forKey: "debugCloudLists") }

    /// Set once the launch actions ran, so reopening the main window doesn't run them again.
    static var didRunLaunchActions = false
}

/// Runs the window-opening launch options once the main window is on screen.
struct DebugLaunchActions: ViewModifier {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @EnvironmentModel private var model
    @Environment(AppListTransfer.self) private var appLists

    func body(content: Content) -> some View {
        content.task {
            guard !LaunchOptions.didRunLaunchActions else { return }
            LaunchOptions.didRunLaunchActions = true
            DebugSnapshot.install()
            DebugClick.install()
            DebugScroll.install()
            DebugLooksActive.announceRepeatedly()
            if LaunchOptions.opensActivityLog {
                openWindow(id: AppWindow.activityLog)
            }
            if let path = LaunchOptions.importAppsPath {
                appLists.open(URL(fileURLWithPath: (path as NSString).expandingTildeInPath), model: model)
            }
            if let kind = LaunchOptions.bannerKind {
                Task {
                    try? await Task.sleep(for: .seconds(LaunchOptions.bannerDelay))
                    model.showBanner(Self.sampleBanner(kind), kind: kind)
                }
            }
            // Only ever against the read-only backends of safe mode: the install is played, never run.
            if let id = LaunchOptions.installAppID, LaunchOptions.safeMode {
                Task {
                    let appID = AppID(rawValue: id)
                    // The catalog comes from the cache at once; the package managers are known once the installed
                    // apps were read. Before that, `install` finds no source and only shows a toast.
                    for _ in 0..<60 where model.app(appID) == nil || !model.hasLoadedInstalled {
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    model.install(appID)
                }
            }
            if LaunchOptions.scrollY > 0 {
                Task {
                    try? await Task.sleep(for: .seconds(LaunchOptions.scrollDelay))
                    Self.scrollMainPage(to: LaunchOptions.scrollY)
                }
            }
            guard LaunchOptions.opensSettings else { return }
            // Let the main window finish becoming key first, or it ends up in front of Settings.
            try? await Task.sleep(for: .milliseconds(400))
            // Without activating Hoppery: a Debug window never comes in front of other apps' windows.
            openSettings()
        }
    }

    /// A toast of each kind, with texts the app really shows.
    private static func sampleBanner(_ kind: BannerMessage.Kind) -> String {
        switch kind {
        case .done: "Support information copied"
        case .info: "Hoppery quit unexpectedly last time. Details are in Help → Copy Support Information."
        case .problem: "Couldn’t load the latest apps. You’re offline."
        }
    }

    /// Scrolls the page in the main window (its scroll view with the tallest content) like the trackpad would.
    private static func scrollMainPage(to y: CGFloat) {
        var best: NSScrollView?
        for window in NSApp.windows where window.isVisible {
            var stack: [NSView] = window.contentView.map { [$0] } ?? []
            while let view = stack.popLast() {
                if let scrollView = view as? NSScrollView, scrollView.frame.width > 600,
                   (scrollView.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0) {
                    best = scrollView
                }
                stack.append(contentsOf: view.subviews)
            }
        }
        guard let best else { return }
        best.contentView.scroll(to: NSPoint(x: 0, y: y))
        best.reflectScrolledClipView(best.contentView)
    }
}

/// `-debugRequestUninstall`: calls `requestUninstall` for the app once the catalog has it, as "Uninstall…" in its
/// context menu does.
struct DebugRequestUninstall: ViewModifier {
    @Environment(\.requestUninstall) private var requestUninstall
    @EnvironmentModel private var model
    /// Once per launch, not once per page.
    private static var didRun = false

    func body(content: Content) -> some View {
        content.task {
            guard let id = LaunchOptions.requestUninstallAppID, !Self.didRun else { return }
            Self.didRun = true
            let appID = AppID(rawValue: id)
            for _ in 0..<60 where model.app(appID) == nil {
                try? await Task.sleep(for: .milliseconds(500))
            }
            requestUninstall(appID)
        }
    }
}

/// `-debugLooksActive YES`: the windows draw as the active app's key window although the app stays in the
/// background, so a picture of a background window shows the accent colors (an inactive window draws prominent
/// buttons gray). The windows don't move or take keyboard input.
///
/// Swizzles `isKeyWindow`, `isMainWindow`, `NSApplication.isActive` and AppKit's key-appearance getters to return
/// true, then posts the notifications AppKit and SwiftUI listen for.
enum DebugLooksActive {
    private static let isOn = UserDefaults.standard.bool(forKey: "debugLooksActive")

    static func installIfRequested() {
        guard isOn else { return }
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        let windowQuestions = ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance",
                               "_hasKeyAppearance", "_hasMainAppearance", "_hasActiveAppearance", "_hasActiveControls"]
        var targets: [(AnyClass, Selector)] = windowQuestions.map { (NSWindow.self, NSSelectorFromString($0)) }
        targets.append((NSApplication.self, NSSelectorFromString("isActive")))
        for (cls, selector): (AnyClass, Selector) in targets {
            // Only methods that exist and answer with a Bool.
            guard let method = class_getInstanceMethod(cls, selector),
                  let encoding = method_getTypeEncoding(method),
                  ["c", "B"].contains(String(cString: encoding).prefix(1)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
    }

    /// A few times over the first seconds: the window may not be on screen yet when the first view appears, and a
    /// window opened later (Settings) has to hear it too.
    static func announceRepeatedly() {
        guard isOn else { return }
        Task { @MainActor in
            for delay in [0, 0.3, 1, 2.5, 5] {
                try? await Task.sleep(for: .seconds(delay))
                announce()
            }
        }
    }

    /// What AppKit and SwiftUI hear when an app comes forward.
    private static func announce() {
        guard isOn else { return }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        for window in NSApp.windows {
            NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        }
    }
}

/// Pictures of the app's own windows, drawn by the app instead of captured from the screen, so they come out the
/// same when the window is covered, on another Space or behind the lock screen. System materials draw flat this way,
/// and without vibrancy some text colors differ (the toolbar search field's query draws white).
///
/// Post the distributed notification `com.benjaminhuebner.Hoppery.debugSnapshot` with a PNG path under
/// `/private/tmp/` as its object. The largest visible window goes to that path, further ones to `…-1.png`, `…-2.png`.
enum DebugSnapshot {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.benjaminhuebner.Hoppery.debugSnapshot"), object: nil, queue: .main
        ) { notification in
            guard let path = notification.object as? String, path.hasPrefix("/private/tmp/"), path.hasSuffix(".png") else { return }
            MainActor.assumeIsolated { write(to: path) }
        }
    }

    private static func write(to path: String) {
        for (index, window) in NSApp.debugTargetWindows.enumerated() {
            // The frame view, so the toolbar and title bar are in the picture.
            guard let view = window.contentView?.superview ?? window.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let file = index == 0 ? path : path.replacingOccurrences(of: ".png", with: "-\(index).png")
            try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        }
    }
}

/// A real click into this instance's own main window without moving the pointer: mouse-down and mouse-up go into
/// this app's event queue (`NSApplication.postEvent`), so they take the path of a click from the screen (event
/// monitors, the window's hit test with its title bar and toolbar on top, the control's tracking) without leaving
/// this process. Pressing through accessibility doesn't show what a click reaches, e.g. under the title bar.
///
/// Post the distributed notification `com.benjaminhuebner.Hoppery.debugClick` with "x,y" as its object, in points
/// from the top-left corner of the largest visible window ("x,y,x2,y2" presses at the first point and releases at
/// the second). Use it with `-debugLooksActive YES`: a window that isn't key takes the first click only to become key.
enum DebugClick {
    private static var observer: NSObjectProtocol?

    static func install() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.benjaminhuebner.Hoppery.debugClick"), object: nil, queue: .main
        ) { notification in
            let parts = (notification.object as? String ?? "").split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 || parts.count == 4 else { return }
            let release = parts.count == 4 ? CGPoint(x: parts[2], y: parts[3]) : CGPoint(x: parts[0], y: parts[1])
            MainActor.assumeIsolated { click(x: parts[0], y: parts[1], releaseAt: release) }
        }
    }

    /// Presses at `x`, `y` and lets go at `releaseAt` ("x,y,x2,y2": a press that is dragged off a control).
    private static func click(x: Double, y: Double, releaseAt: CGPoint) {
        guard let window = NSApp.debugTargetWindows.first else { return }
        // A sheet takes the clicks of the window it is attached to.
        let target = window.attachedSheet ?? window
        let offset = target === window ? CGPoint.zero
            : CGPoint(x: target.frame.minX - window.frame.minX, y: window.frame.maxY - target.frame.maxY)
        func location(_ point: CGPoint) -> NSPoint {
            NSPoint(x: point.x - offset.x, y: target.frame.height - (point.y - offset.y))
        }
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            let point = type == .leftMouseDown ? CGPoint(x: x, y: y) : releaseAt
            return NSEvent.mouseEvent(with: type, location: location(point), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        }
        guard let down = event(.leftMouseDown) else { return }
        NSLog("Hoppery debugClick at %.0f,%.0f in window %ld", x, y, target.windowNumber)
        NSApp.postEvent(down, atStart: false)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            if let up = event(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
        }
    }
}

extension NSApplication {
    /// The visible windows larger than 200 × 150 pt, largest first: the debug notifications address the first.
    var debugTargetWindows: [NSWindow] {
        windows
            .filter { $0.isVisible && $0.frame.width > 200 && $0.frame.height > 150 }
            .sorted { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }
    }
}
#endif
