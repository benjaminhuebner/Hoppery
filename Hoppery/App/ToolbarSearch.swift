//
//  ToolbarSearch.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.11.26.
//

import AppKit
import SwiftUI

/// The store window's search field, in the middle of the toolbar.
///
/// It is AppKit's own `NSSearchField` in a principal toolbar item, whose frame is the capsule it draws, so a click
/// anywhere in the capsule puts the cursor in it. SwiftUI's `.searchable(placement: .toolbarPrincipal)` shows no
/// field at all on macOS 26, and on macOS 27 takes clicks only in a strip in the middle of its capsule.
///
/// The field stands outside the navigation stack, so typing goes on while pages change under it. SwiftUI's focus
/// state doesn't reach into a toolbar item's view host, so the cursor is put in and taken out through the window's
/// first responder: `ToolbarSearchFocus` for ⌘F, `SearchFocusRelease` for a click elsewhere and a pushed page,
/// `SidebarWidthPin` for the launch (the window opens without the cursor in it).
struct ToolbarSearch: ViewModifier {
    @Binding var text: String

    static let prompt = "Search apps"

    func body(content: Content) -> some View {
        content
            .toolbar(removing: .title)
            .toolbar {
                // The capsule is the toolbar's glass, which every item gets; the field fills it.
                ToolbarItem(placement: .principal) {
                    ToolbarSearchField(text: $text)
                }
                // The window has no title, so without the spacer the trailing items would line up beside Back.
                // No Forward button: ⌘], the mouse's forward button and a swipe go forward.
                ToolbarSpacer(.flexible)
            }
    }
}

/// The search field itself: as wide as the system's toolbar search field in a 1240 pt window, narrower in a narrow
/// window.
private struct ToolbarSearchField: View {
    @Binding var text: String

    private static let width: CGFloat = 508
    /// What still holds the prompt.
    private static let minimumWidth: CGFloat = 160

    var body: some View {
        NativeSearchField(text: $text, prompt: ToolbarSearch.prompt)
            .frame(minWidth: Self.minimumWidth, idealWidth: Self.width, maxWidth: Self.width)
    }
}

/// `NSSearchField` for SwiftUI: the query follows every keystroke and the field's clear button; Esc clears the query,
/// and with nothing typed it ends typing.
private struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        // The toolbar's control size: the capsule is as tall as the toolbar's other controls.
        field.controlSize = .large
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .large))
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.delegate = context.coordinator
        field.stringValue = text
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        // Only when the query changed elsewhere (a cleared search, a launch argument): setting it while typing would
        // move the cursor.
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        /// Every keystroke (`sendsSearchStringImmediately`) and the clear button.
        @objc func searchChanged(_ sender: NSSearchField) {
            take(sender.stringValue)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            take(field.stringValue)
        }

        /// Esc with nothing typed ends typing (with a query the field clears it itself).
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)),
                  (control as? NSSearchField)?.stringValue.isEmpty == true else { return false }
            SearchFocusRelease.release()
            return true
        }

        private func take(_ value: String) {
            if text.wrappedValue != value { text.wrappedValue = value }
        }
    }
}

/// Puts the cursor into the store window's search field (`ToolbarSearch`) for ⌘F. The field is the one editable text
/// field in the window's toolbar, which lies in the title bar, beside the window's content view. One pass over the
/// title bar's views per request; nothing is watched or changed.
@MainActor
enum ToolbarSearchFocus {
    static func focus() {
        for window in NSApp.windows where window.identifier?.rawValue.hasPrefix(AppWindow.main) == true {
            guard let field = searchField(in: window), window.firstResponder !== field.currentEditor() else { continue }
            window.makeFirstResponder(field)
        }
    }

    private static func searchField(in window: NSWindow) -> NSTextField? {
        guard let content = window.contentView, let frame = content.superview else { return nil }
        var stack = frame.subviews.filter { $0 !== content }
        while let view = stack.popLast() {
            if let field = view as? NSTextField, field.isEditable { return field }
            stack.append(contentsOf: view.subviews)
        }
        return nil
    }
}
