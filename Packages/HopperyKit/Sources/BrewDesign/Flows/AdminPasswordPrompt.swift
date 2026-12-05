//
//  AdminPasswordPrompt.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 03.12.26.
//

import AppKit
import BrewCore
import SwiftUI

extension View {
    /// Asks once for the account password for Hoppery's helper, which checks it and keeps it in the System keychain,
    /// so Homebrew's administrator steps run without a dialog. macOS's own alert, with the account's name filled in
    /// above the password field, so it reads as the Mac's login password and not as a new one.
    public func adminPasswordPrompt(isPresented: Binding<Bool>) -> some View {
        modifier(AdminPasswordPromptModifier(isPresented: isPresented))
    }
}

private struct AdminPasswordPromptModifier: ViewModifier {
    @Binding var isPresented: Bool
    @EnvironmentModel private var model
    @State private var window = WindowBox()
    @State private var prompt: AdminPasswordAlert?

    func body(content: Content) -> some View {
        content
            .background(WindowReader(box: window))
            .onChange(of: isPresented) { _, shown in
                guard shown, prompt == nil else { return }
                guard let host = window.window else {
                    isPresented = false
                    return
                }
                let alert = AdminPasswordAlert { [model] password in try await model.storeAdminPassword(password) }
                prompt = alert
                alert.present(over: host) {
                    prompt = nil
                    isPresented = false
                }
            }
    }
}

/// The window a view is in, found once it is in one.
@MainActor
private final class WindowBox {
    weak var window: NSWindow?
}

private struct WindowReader: NSViewRepresentable {
    let box: WindowBox

    func makeNSView(context: Context) -> NSView {
        ReaderView(box: box)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        let box: WindowBox

        init(box: WindowBox) {
            self.box = box
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            box.window = window
        }
    }
}

/// The alert itself. Allow checks the password while the alert stays up; a refusal shakes it, as macOS's own password
/// dialog does, and says why where the explanation was.
@MainActor
final class AdminPasswordAlert: NSObject {
    private let alert: NSAlert
    private let passwordField = NSSecureTextField()
    private let allowButton: NSButton
    private let cancelButton: NSButton
    private let store: (String) async throws -> Void
    private var isChecking = false

    static let explanation = String(
        localized: "Enter the password you use to log in to this Mac. Hoppery’s helper keeps it in this Mac’s keychain.",
        bundle: #bundle
    )

    init(store: @escaping (String) async throws -> Void) {
        let alert = NSAlert()
        alert.icon = Self.lockIcon
        alert.messageText = String(localized: "Hoppery wants to install apps without asking for your password.",
                                   bundle: #bundle)
        alert.informativeText = Self.explanation
        allowButton = alert.addButton(withTitle: String(localized: "Allow", bundle: #bundle))
        cancelButton = alert.addButton(withTitle: String(localized: "Cancel", bundle: #bundle))
        self.alert = alert
        self.store = store
        super.init()
        // Allow keeps the alert up while the helper checks the password; Cancel ends it as usual.
        allowButton.target = self
        allowButton.action = #selector(allow)

        let userName = NSTextField(string: NSFullUserName())
        userName.isEditable = false
        userName.isSelectable = false
        userName.bezelStyle = .roundedBezel
        userName.setAccessibilityLabel(String(localized: "User Name", bundle: #bundle))
        passwordField.placeholderString = String(localized: "Password", bundle: #bundle)
        passwordField.bezelStyle = .roundedBezel
        passwordField.setAccessibilityLabel(String(localized: "Password", bundle: #bundle))
        let stack = NSStackView(views: [userName, passwordField])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 236, height: 56)
        for field in [userName, passwordField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 236).isActive = true
        }
        alert.accessoryView = stack
    }

    /// A padlock with Hoppery's icon on its corner, as macOS's own password dialogs show the asking app. Drawn when
    /// shown, so it follows light and dark.
    private static var lockIcon: NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            let configuration = NSImage.SymbolConfiguration(pointSize: 44, weight: .regular)
                .applying(.init(hierarchicalColor: .labelColor))
            if let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                let size = lock.size
                lock.draw(in: NSRect(x: (rect.width - size.width) / 2 - 6, y: 10, width: size.width, height: size.height))
            }
            NSApp.applicationIconImage.draw(in: NSRect(x: rect.width - 32, y: 0, width: 32, height: 32))
            return true
        }
    }

    func present(over window: NSWindow, completion: @escaping () -> Void) {
        alert.window.initialFirstResponder = passwordField
        alert.beginSheetModal(for: window) { _ in completion() }
        alert.window.makeFirstResponder(passwordField)
    }

    @objc private func allow() {
        let password = passwordField.stringValue
        guard !password.isEmpty, !isChecking else { return }
        isChecking = true
        setControlsEnabled(false)
        Task {
            do {
                try await store(password)
                alert.window.sheetParent?.endSheet(alert.window, returnCode: .alertFirstButtonReturn)
            } catch {
                refuse(with: error.brewMessage)
            }
            isChecking = false
        }
    }

    private func refuse(with message: String) {
        alert.informativeText = message
        alert.layout()
        passwordField.stringValue = ""
        setControlsEnabled(true)
        alert.window.makeFirstResponder(passwordField)
        shake()
    }

    private func setControlsEnabled(_ enabled: Bool) {
        passwordField.isEnabled = enabled
        allowButton.isEnabled = enabled
        cancelButton.isEnabled = enabled
    }

    /// Side to side a few times, as macOS's password dialog does after a wrong password. Not with Reduce Motion.
    private func shake() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let window = alert.window
        let origin = window.frame.origin
        let animation = CAKeyframeAnimation()
        animation.values = [0, -10, 10, -8, 8, -4, 4, 0].map { NSValue(point: NSPoint(x: origin.x + $0, y: origin.y)) }
        animation.duration = 0.4
        window.animations = [NSAnimatablePropertyKey("frameOrigin"): animation]
        window.animator().setFrameOrigin(origin)
    }
}
