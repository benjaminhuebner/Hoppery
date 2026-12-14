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
        (AppDelegate.model?.selfUpdater as? AppUpdater)?.start()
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

    /// Handles Quit and every quit Apple event. AppKit drops a quit request while a sheet is attached, so the
    /// onboarding sheet is taken down first (the next launch resumes it); other sheets must be answered first.
    @MainActor
    static func quit(replyingTo reply: NSAppleEventDescriptor? = nil) {
        guard let hideOnboarding = hideOnboardingForQuit else {
            if hasAttachedSheet {
                NSSound.beep()
            } else {
                NSApp.terminate(nil)
            }
            // Still running (a sheet is up, or the quit was cancelled): tell the sender, e.g. logout.
            reply?.setParam(NSAppleEventDescriptor(int32: Int32(userCanceledErr)), forKeyword: keyErrorNumber)
            return
        }
        hideOnboarding()
        Task { @MainActor in
            // Wait for the sheet's dismissal; a sheet on top of it (the password sheet) goes first.
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(1500)
            while hasAttachedSheet, clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            // End any sheet still attached, innermost first, or the quit would be dropped again.
            for window in NSApp.windows { endSheets(of: window) }
            // From the run loop, not this task: `terminate` may wait in its own run loop (`cancelThenQuit`), and
            // main-actor tasks don't run while a main-queue block is inside that wait.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        }
    }

    @MainActor
    private static var hasAttachedSheet: Bool {
        NSApp.windows.contains { $0.attachedSheet != nil }
    }

    @MainActor
    private static func endSheets(of window: NSWindow) {
        guard let sheet = window.attachedSheet else { return }
        endSheets(of: sheet)
        window.endSheet(sheet)
    }

    @objc private func handleQuitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        MainActor.assumeIsolated { AppDelegate.quit(replyingTo: reply) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Closing the store window quits (`MainWindowLifecycle`); closing any other last window doesn't.
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reply = terminateReply()
        AppDelegate.isTerminating = reply != .terminateCancel
        return reply
    }

    private func terminateReply() -> NSApplication.TerminateReply {
        guard let model = AppDelegate.model, !model.activeOperations.isEmpty else { return .terminateNow }
        // During the first run the only work is the setup's own, which the next launch resumes. Asking here would
        // keep System Settings' "Quit & Reopen" (after App Management is allowed) from reopening Hoppery.
        if !model.preferences.hasCompletedOnboarding {
            return cancelThenQuit(model.activeOperations)
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Hoppery Is Still Working")
        alert.informativeText = Self.quitWarning(for: model.activeOperations)
        alert.addButton(withTitle: String(localized: "Keep Running"))
        // Not destructive-styled: quitting is what the person chose, and red text on the alert's glass is unreadable
        // over a red desktop.
        alert.addButton(withTitle: String(localized: "Quit"))
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        return cancelThenQuit(model.activeOperations)
    }

    /// Cancels the operations, so their child processes get SIGTERM and their cleanup runs, and quits once all have
    /// finished (after at most 10 s).
    private func cancelThenQuit(_ operations: [BrewOperation]) -> NSApplication.TerminateReply {
        operations.forEach { $0.cancel() }
        Task { @MainActor in
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(10)
            while operations.contains(where: { !$0.isFinished }), clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Names the single operation that quitting stops, or "everything in progress"; only an install or an update can
    /// leave an app half installed.
    private static func quitWarning(for operations: [BrewOperation]) -> String {
        let leavesHalfInstalled: (BrewOperation) -> Bool = { $0.kind == .install || $0.kind == .update }
        if operations.count == 1, let operation = operations.first, !operation.title.isEmpty {
            let title = operation.title
            return switch operation.kind {
            case .install: String(localized: "Quitting now stops installing \(title). It may be left half installed.")
            case .update: String(localized: "Quitting now stops updating \(title). It may be left half installed.")
            case .bootstrap: String(localized: "Quitting now stops installing \(title).")
            case .maintenance: String(localized: "Quitting now stops updating \(title).")
            case .uninstall: String(localized: "Quitting now stops removing \(title).")
            }
        }
        return operations.contains(where: leavesHalfInstalled)
            ? String(localized: "Quitting now stops everything in progress. An app may be left half installed.")
            : String(localized: "Quitting now stops everything in progress.")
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
