//
//  MainWindowLifecycle.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 16.11.26.
//

import AppKit
import BrewCore
import SwiftUI

/// Closing the store window quits Hoppery, and Settings and the Activity Log close with it; HopperyAgent keeps
/// updating apps while Hoppery is closed. Running work isn't cancelled: Hoppery finishes it without a window and
/// quits then, unless the window is opened again meanwhile.
@MainActor
enum MainWindowLifecycle {
    /// Waits for the running work before quitting; cancelled when the window opens again.
    private static var waitTask: Task<Void, Never>?

    static func mainWindowDidClose() {
        guard !AppDelegate.isTerminating else { return }
        guard let model = AppDelegate.model, !model.activeOperations.isEmpty else {
            NSApp.terminate(nil)
            return
        }
        waitTask?.cancel()
        waitTask = Task {
            while !Task.isCancelled, !(AppDelegate.model?.activeOperations.isEmpty ?? true) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !Task.isCancelled else { return }
            NSApp.terminate(nil)
        }
    }

    /// The store window is open again (the Dock icon, File → Open): Hoppery stays.
    static func mainWindowDidOpen() {
        waitTask?.cancel()
        waitTask = nil
    }
}

/// Put behind the store window's content: reports when that window opens and closes (`MainWindowLifecycle`).
struct MainWindowObserver: NSViewRepresentable {
    func makeNSView(context: Context) -> ObservingView { ObservingView() }
    func updateNSView(_ nsView: ObservingView, context: Context) {}

    final class ObservingView: NSView {
        private var closeObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            closeObserver = nil
            guard let window else { return }
            MainWindowLifecycle.mainWindowDidOpen()
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated { MainWindowLifecycle.mainWindowDidClose() }
            }
        }

        isolated deinit {
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        }
    }
}
