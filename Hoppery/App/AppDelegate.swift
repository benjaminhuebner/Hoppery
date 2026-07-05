//
//  AppDelegate.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 05.07.26.
//

import AppKit
import BrewCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by `HopperyApp.init` before the delegate receives any callbacks.
    nonisolated(unsafe) static var model: HopperyModel?

    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        switch LaunchOptions.appearance {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        DebugLooksActive.installIfRequested()
        DebugAutoScroll.startIfRequested()
        DebugLightRows.startIfRequested()
        #endif
        // Quit requests come here instead of AppKit's handler, which drops them while a sheet is up (see `quit`).
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleQuitEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication)
        )
        // Don't wait for the main window: a login launch may not show one. `start()` runs only once.
        Task { @MainActor in await AppDelegate.model?.start() }
        // Safe-mode Debug runs share the real app's preferences, so they leave the crash check to it.
        #if DEBUG
        if !LaunchOptions.safeMode { AppDelegate.model?.noteCrashSinceLastLaunch() }
        #else
        AppDelegate.model?.noteCrashSinceLastLaunch()
        #endif
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in await AppDelegate.model?.resumeIfDue() }
        }
    }

    /// Set once Hoppery is quitting, so the windows closing on the way out don't start another quit.
    nonisolated(unsafe) static var isTerminating = false

    // MARK: - Quitting while the onboarding is up

    /// Set by the store window while its onboarding is up: takes the sheet down, so Hoppery can quit.
    nonisolated(unsafe) static var hideOnboardingForQuit: (@MainActor () -> Void)?

    @objc private func handleQuitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        MainActor.assumeIsolated { AppDelegate.quit(replyingTo: reply) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Closing the store window quits (`MainWindowLifecycle`); closing any other last window doesn't.
        false
    }

    private func terminateReply() -> NSApplication.TerminateReply {
        guard let model = AppDelegate.model, !model.activeOperations.isEmpty else { return .terminateNow }
        // During the first run the only work is the setup's own, which the next launch resumes. Asking here would
        // keep System Settings' "Quit & Reopen" (after App Management is allowed) from reopening Hoppery.
        if !model.preferences.hasCompletedOnboarding {
            return cancelThenQuit(model.activeOperations)
        }
        let alert = NSAlert()
        alert.messageText = "Hoppery Is Still Working"
        alert.informativeText = Self.quitWarning(for: model.activeOperations)
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit Anyway")
        alert.buttons[1].hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        return cancelThenQuit(model.activeOperations)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task { @MainActor in
            // Back from System Settings, the helper or the updater may have been allowed or switched off.
            await AppDelegate.model?.refreshBackgroundItems()
            await AppDelegate.model?.resumeIfDue()
            // What was installed or removed in Terminal while Hoppery was in the background.
            await AppDelegate.model?.refreshInstalledAfterActivation()
        }
    }
}
