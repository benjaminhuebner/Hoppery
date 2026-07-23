//
//  FilterField.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 23.07.26.
//

import AppKit
import SwiftUI

/// An `NSSearchField` that filters a list on the page (the store search is in the toolbar). It sits at the trailing
/// end of the page's `ControlRow`.
///
/// ```swift
/// FilterField("Filter", text: $filter)
///     .frame(width: 200)
/// ```
public struct FilterField: NSViewRepresentable {
    private let prompt: String
    @Binding private var text: String

    public init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        self._text = text
    }

    public func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.controlSize = .regular
        field.delegate = context.coordinator
        // The clear button sends the action without a text change notification.
        field.target = context.coordinator
        field.action = #selector(Coordinator.searched(_:))
        field.setAccessibilityLabel(prompt)
        return field
    }

    public func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    public final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        public func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }

        @objc func searched(_ sender: NSSearchField) {
            if text.wrappedValue != sender.stringValue { text.wrappedValue = sender.stringValue }
        }
    }
}
