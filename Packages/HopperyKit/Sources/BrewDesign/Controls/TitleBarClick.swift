//
//  TitleBarClick.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.11.26.
//

import AppKit
import SwiftUI

extension View {
    /// Makes a round control clickable where it lies under the window's title bar.
    ///
    /// The title bar lies over the top ~32 pt of the content (also while the toolbar is hidden) and takes every click
    /// there as a window drag, so a SwiftUI control under it never sees the click. This takes the mouse-down and
    /// mouse-up on the control's circle with a local event monitor before the window does, and runs `action`. The
    /// control's own action stays for the keyboard and accessibility; give both the same closure.
    public func clickableUnderTitleBar(_ action: @escaping () -> Void) -> some View {
        background { TitleBarClick(action: action) }
    }
}

private struct TitleBarClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ClickView {
        let view = ClickView()
        view.action = action
        return view
    }

    static func dismantleNSView(_ view: ClickView, coordinator: ()) {
        view.removeMonitor()
    }
}
